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
# datasets in data/ and site_canopy_hakai.csv in KELPBIODATA_LOCAL (written by
# data-raw/supplement_hakai.R). A site code is written as the first spelling of
# its site in the key.
#
# The survey_in_situ sheets hold one density survey per site-year (per plot and
# year for Macrocystis), not only the cover calibration's surveys in data/
# (in_situ_nereo() and in_situ_macro()).

source("data-raw/site_key.R")
source("data-raw/hakai_pkg.R")
source("data-raw/density_hakai.R")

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

load_codes <- function(name) {
  env <- new.env()
  load(file.path("data", stringr::str_c(name, ".rda")), envir = env)
  data <- tibble::as_tibble(env[[name]])
  dplyr::mutate(data, dplyr::across(dplyr::where(is.factor), as.character))
}

load_data <- function(name) {
  data <- name_sites(load_codes(name))
  if ("year" %in% names(data)) {
    data$year <- as.integer(data$year)
  }
  data
}

name_sites <- function(data) {
  if ("site" %in% names(data)) {
    data$site <- site_name(data$site)
  }
  # Survey ids are "<code> <year>".
  if ("survey_id" %in% names(data)) {
    code <- stringr::str_extract(data$survey_id, "^\\S+")
    data$survey_id <- stringr::str_c(
      site_name(code),
      stringr::str_remove(data$survey_id, "^\\S+")
    )
  }
  data
}

local_dir <- Sys.getenv("KELPBIODATA_LOCAL")
if (!nzchar(local_dir) || !dir.exists(local_dir)) {
  stop(
    "Set KELPBIODATA_LOCAL to the directory of the unpublished Hakai Institute files.",
    call. = FALSE
  )
}

# Peak-season maps only, as for the cover calibration (pair_dives()).
site_canopy <- readr::read_csv(
  file.path(local_dir, "site_canopy_hakai.csv"),
  show_col_types = FALSE,
  progress = FALSE
) |>
  dplyr::filter(month_of(date_drone) %in% peak_months)

# The canopy maps of a species at its monitoring sites: the sites of its
# calibration surveys (`surveys` with canopy columns). Maps of the species at
# the other species' sites are left out.
survey_canopy <- function(species, surveys) {
  monitored <- unique(surveys$site[!is.na(surveys$canopy_area_m2)])
  site_canopy |>
    dplyr::filter(species == .env$species) |>
    dplyr::transmute(
      site = site_name(site),
      year = as.integer(year),
      canopy_area_m2,
      canopy_tide_height_m = tide_height_m,
      classified_area_m2
    ) |>
    dplyr::filter(site %in% monitored)
}

# The dive of each group (site or plot, and year) nearest a canopy map of its
# site that year or, without one, nearest July 31, at peak biomass. A dive's
# `site` is its canopy site.
nearest_dives <- function(dives, species, by) {
  maps <- site_canopy |>
    dplyr::filter(species == .env$species) |>
    dplyr::distinct(map_site = site, year = as.integer(year), date_drone)
  dives |>
    dplyr::mutate(map_site = site) |>
    dplyr::left_join(
      maps,
      by = c("map_site", "year"),
      relationship = "many-to-many"
    ) |>
    dplyr::mutate(
      target = dplyr::coalesce(
        date_drone,
        as.Date(stringr::str_c(year, "-07-31"))
      ),
      lag_days = abs(as.numeric(date_dive - target))
    ) |>
    dplyr::slice_min(
      lag_days,
      n = 1,
      with_ties = FALSE,
      by = dplyr::all_of(by)
    ) |>
    dplyr::select(-map_site, -date_drone, -target, -lag_days)
}

# One density survey per site-year: the dive nearest a map of its plot, within
# 21 days, with the plot's canopy, as for the cover calibration in data/; else
# the peak-season dive nearest_dives() picks, without canopy columns. Unlike
# data/, site-years sized only by cumulative blade length are kept: their
# plants' sizes and weights come from the size and weight models.
in_situ_nereo <- function() {
  dives <- dives_nereo()
  calibration <- pair_dives("nereo", dives) |>
    dplyr::transmute(
      survey_id = stringr::str_c(site, year, sep = " "),
      site,
      year,
      survey_area_m2,
      plants = as.integer(plants),
      plot_area_m2,
      canopy_area_m2,
      canopy_tide_height_m = tide_height_m
    )
  others <- dives |>
    dplyr::anti_join(calibration, by = c("site", "year")) |>
    dplyr::filter(month_of(date_dive) %in% peak_months) |>
    nearest_dives("nereo", by = c("site", "year")) |>
    dplyr::transmute(
      survey_id = stringr::str_c(site, year, sep = " "),
      site,
      year,
      survey_area_m2,
      plants = as.integer(plants)
    )
  surveys <- dplyr::bind_rows(calibration, others) |>
    dplyr::arrange(site, year)
  stopifnot(!anyDuplicated(surveys$survey_id))
  name_sites(surveys)
}

# As in_situ_nereo(), per plot and year (a survey id is "<plot> <year>"), with
# the size census of the added surveys built from their transects.
in_situ_macro <- function() {
  calibration <- load_codes("data_in_situ_hakai_macro")
  calibration$year <- as.integer(calibration$year)
  calibration_plots <- tibble::tibble(
    site = stringr::str_extract(calibration$survey_id, "^\\S+"),
    year = calibration$year
  )
  density <- density_macro()
  transects <- transects_macro(density)
  others <- dives_macro(transects) |>
    dplyr::anti_join(calibration_plots, by = c("site", "year")) |>
    dplyr::filter(month_of(date_dive) %in% peak_months) |>
    dplyr::mutate(plot = site, site = site_macro(plot)) |>
    nearest_dives("macro", by = c("plot", "year")) |>
    dplyr::mutate(survey_id = stringr::str_c(plot, year, sep = " "))
  census <- dplyr::bind_rows(
    load_codes("data_size_census_hakai_macro"),
    census_macro(density, transects, others)
  )
  surveys <- dplyr::bind_rows(
    calibration,
    dplyr::select(others, survey_id, site, year, survey_area_m2)
  ) |>
    dplyr::arrange(site, year, survey_id)
  stopifnot(
    !anyDuplicated(surveys$survey_id),
    all(census$survey_id %in% surveys$survey_id)
  )
  list(survey_in_situ = name_sites(surveys), size_census = name_sites(census))
}

nereo_surveys <- in_situ_nereo()
macro_surveys <- in_situ_macro()

workbooks <- list(
  nereo = list(
    weight = load_data("data_weight_hakai_nereo"),
    size_sample = load_data("data_size_sample_hakai_nereo"),
    survey_in_situ = nereo_surveys,
    survey_canopy = survey_canopy("nereo", nereo_surveys),
    wetdry = load_data("data_wetdry_hakai_nereo"),
    carbon = load_data("data_carbon_hakai_nereo"),
    nitrogen = load_data("data_nitrogen_hakai_nereo")
  ),
  macro = list(
    weight = load_data("data_weight_hakai_macro"),
    size_census = macro_surveys$size_census,
    survey_in_situ = macro_surveys$survey_in_situ,
    survey_canopy = survey_canopy("macro", macro_surveys$survey_in_situ),
    wetdry = load_data("data_wetdry_hakai_macro"),
    carbon = load_data("data_carbon_hakai_macro"),
    nitrogen = load_data("data_nitrogen_hakai_macro")
  )
)

for (species in names(workbooks)) {
  writexl::write_xlsx(
    workbooks[[species]],
    file.path(out_dir, stringr::str_c("hakai-", species, ".xlsx"))
  )
}
