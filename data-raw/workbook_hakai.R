# Writes the Hakai Institute data as kelpbioshiny workbooks, one per species,
# with the real site names, for the Hakai Institute to upload to the app. The
# workbooks hold site names, so they are written outside the repository and
# never committed:
#
#   KELPBIODATA_SITE_KEY=<csv> KELPBIODATA_LOCAL=<dir> KELPBIODATA_WORKBOOKS=<dir> \
#     Rscript data-raw/workbook_hakai.R
#
# Each workbook has the app's sheets (weight, size_sample or size_census,
# survey_in_situ, survey_canopy, wetdry, carbon, and nitrogen), built from the
# datasets in data/, the dives_*.csv files in data-raw/real/ (both written by
# data-raw/data_hakai.R), and site_canopy_hakai.csv in KELPBIODATA_LOCAL
# (written by data-raw/supplement_hakai.R). A site code is written as the first
# spelling of its site in the key.
#
# The survey_in_situ sheets hold one peak-season density survey per site-year
# (per plot and year for Macrocystis), not only the cover calibration's surveys
# in data/ (peak_dives()).

source("data-raw/site_key.R")
source("data-raw/hakai_pkg.R")

out_dir <- Sys.getenv("KELPBIODATA_WORKBOOKS")
if (!nzchar(out_dir) || !dir.exists(out_dir)) {
  stop("Set KELPBIODATA_WORKBOOKS to an existing directory.", call. = FALSE)
}
if (startsWith(normalizePath(out_dir), normalizePath("."))) {
  stop("KELPBIODATA_WORKBOOKS must be outside the repository.", call. = FALSE)
}

site_names <- read_site_key() |>
  dplyr::distinct(site_id, .keep_all = TRUE)

site_name <- function(code) {
  name <- site_names$site[match(as.character(code), site_names$site_id)]
  stopifnot(!anyNA(name))
  name
}

# Site codes become names, also at the start of survey ids.
name_sites <- function(data) {
  if ("site" %in% names(data)) {
    data$site <- site_name(data$site)
  }
  if ("survey_id" %in% names(data)) {
    code <- stringr::str_extract(data$survey_id, "^\\S+")
    data$survey_id <- stringr::str_c(
      site_name(code),
      stringr::str_remove(data$survey_id, "^\\S+")
    )
  }
  data
}

load_data <- function(name) {
  env <- new.env()
  load(file.path("data", stringr::str_c(name, ".rda")), envir = env)
  tibble::as_tibble(env[[name]]) |>
    dplyr::mutate(
      dplyr::across(dplyr::where(is.factor), as.character),
      dplyr::across(dplyr::any_of("year"), as.integer)
    ) |>
    name_sites()
}

read_real <- function(name) {
  readr::read_csv(
    file.path("data-raw/real", stringr::str_c(name, ".csv")),
    show_col_types = FALSE,
    progress = FALSE
  ) |>
    dplyr::mutate(dplyr::across(dplyr::any_of("year"), as.integer))
}

local_dir <- Sys.getenv("KELPBIODATA_LOCAL")
if (!nzchar(local_dir) || !dir.exists(local_dir)) {
  stop(
    "Set KELPBIODATA_LOCAL to the directory of the unpublished Hakai Institute files.",
    call. = FALSE
  )
}

# Peak-season maps only, as for the cover calibration (data-raw/data_hakai.R).
# This drops one map, HAK030 2017 (May), which has no dive within 21 days to
# pair with.
site_canopy <- readr::read_csv(
  file.path(local_dir, "site_canopy_hakai.csv"),
  show_col_types = FALSE,
  progress = FALSE
) |>
  dplyr::filter(month_of(date_drone) %in% peak_months) |>
  dplyr::mutate(year = as.integer(year))

# One peak-season dive per site or plot and year (`by`): the calibration dive,
# else the dive nearest the site's canopy map that year or, without one, July
# 31. Unlike data/, Nereocystis site-years sized only by cumulative blade
# length are kept: their plants' sizes and weights come from the size and
# weight models.
peak_dives <- function(dives, species, by) {
  maps <- site_canopy |>
    dplyr::filter(species == .env$species) |>
    dplyr::select(site, year, date_drone)
  dives |>
    dplyr::filter(month_of(date_dive) %in% peak_months) |>
    dplyr::left_join(
      maps,
      by = c("site", "year"),
      relationship = "many-to-one"
    ) |>
    dplyr::mutate(
      target = dplyr::coalesce(
        date_drone,
        as.Date(stringr::str_c(year, "-07-31"))
      ),
      lag_days = dplyr::if_else(
        is.na(canopy_area_m2),
        abs(as.numeric(date_dive - target)),
        -1
      )
    ) |>
    dplyr::slice_min(
      lag_days,
      n = 1,
      with_ties = FALSE,
      by = dplyr::all_of(by)
    ) |>
    dplyr::select(-date_drone, -target, -lag_days)
}

# The sheets of a workbook of `surveys` and their size data (`size`). If
# `by_date`, survey ids keep the dive date, which is also a date column (the app
# ignores it). Its canopy maps are those at the species' monitoring sites: the
# sites of its calibration surveys.
workbook <- function(species, surveys, size, by_date = FALSE) {
  stopifnot(!anyDuplicated(surveys$survey_id))
  if (by_date) {
    surveys$date <- surveys$date_dive
  } else {
    surveys$survey_id <- year_id(surveys$survey_id)
  }
  surveys <- surveys |>
    dplyr::select(-date_dive, -dplyr::any_of("plot")) |>
    name_sites() |>
    dplyr::arrange(site, survey_id)
  monitored <- unique(surveys$site[!is.na(surveys$canopy_area_m2)])
  canopy <- site_canopy |>
    dplyr::filter(species == .env$species) |>
    dplyr::transmute(
      site = site_name(site),
      year,
      canopy_area_m2,
      canopy_tide_height_m = tide_height_m,
      classified_area_m2
    ) |>
    dplyr::filter(site %in% monitored)
  measure <- function(name) {
    load_data(stringr::str_c("data_", name, "_hakai_", species))
  }
  c(
    list(weight = measure("weight")),
    size,
    list(survey_in_situ = surveys, survey_canopy = canopy),
    sapply(c("wetdry", "carbon", "nitrogen"), measure, simplify = FALSE)
  )
}

dives_nereo <- read_real("dives_hakai_nereo")
dives_macro <- read_real("dives_hakai_macro")
census_macro <- read_real("dives_census_hakai_macro")

peak_nereo <- peak_dives(dives_nereo, "nereo", c("site", "year"))
peak_macro <- peak_dives(dives_macro, "macro", c("plot", "year"))
size_nereo <- list(size_sample = load_data("data_size_sample_hakai_nereo"))
census_peak_macro <- census_macro |>
  dplyr::filter(survey_id %in% peak_macro$survey_id) |>
  dplyr::mutate(survey_id = year_id(survey_id))

# The hakai-*-all-surveys workbooks hold every dive of any month, each
# identified by its date.
workbooks <- list(
  nereo = workbook("nereo", peak_nereo, size_nereo),
  macro = workbook(
    "macro",
    peak_macro,
    list(size_census = name_sites(census_peak_macro))
  ),
  "nereo-all-surveys" = workbook("nereo", dives_nereo, size_nereo, TRUE),
  "macro-all-surveys" = workbook(
    "macro",
    dives_macro,
    list(size_census = name_sites(census_macro)),
    TRUE
  )
)

for (name in names(workbooks)) {
  writexl::write_xlsx(
    workbooks[[name]],
    file.path(out_dir, stringr::str_c("hakai-", name, ".xlsx"))
  )
}
