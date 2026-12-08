# Needs data-raw/hakai_pkg.R and data-raw/site_key.R sourced first.

pair_dives <- function(species, dives) {
  readr::read_csv(
    "data-raw/supplement/plot_canopy_hakai.csv",
    show_col_types = FALSE,
    progress = FALSE
  ) |>
    dplyr::filter(
      species == .env$species,
      month_of(date_drone) %in% peak_months
    ) |>
    dplyr::inner_join(
      dives,
      by = c("site", "year"),
      relationship = "many-to-many"
    ) |>
    dplyr::mutate(lag_days = as.numeric(date_dive - date_drone)) |>
    dplyr::slice_min(
      abs(lag_days),
      n = 1,
      with_ties = FALSE,
      by = c(site, date_drone)
    ) |>
    dplyr::filter(abs(lag_days) <= 21) |>
    dplyr::arrange(site, year)
}

# In 2018 some transects were surveyed twice, by side and again without a
# side; the pass without a side is dropped.
dives_nereo <- function() {
  read_pkg(nereo_pkg, "nereo_density.csv") |>
    dplyr::filter(year_of(date) <= max_year) |>
    dplyr::filter(
      !(is.na(side) & !all(is.na(side))),
      .by = c(site, date, transect)
    ) |>
    dplyr::summarise(
      plants = sum(stipeD, na.rm = TRUE),
      survey_area_m2 = sum(area, na.rm = TRUE),
      .by = c(site, date)
    ) |>
    dplyr::transmute(
      site = site_id(site),
      year = year_of(date),
      date_dive = date,
      plants,
      survey_area_m2
    ) |>
    dplyr::arrange(site, year, date_dive)
}

# Site-years sized only by cumulative blade length, which kelpbio cannot use.
cbl_only_nereo <- function(size_sample) {
  read_pkg(nereo_pkg, "nereo_metrics.csv") |>
    dplyr::mutate(date = as.Date(date1)) |>
    dplyr::filter(year_of(date) <= max_year, !is.na(bladeL1), bladeL1 > 0) |>
    dplyr::distinct(site = site_id(site), year = year_of(date)) |>
    dplyr::anti_join(size_sample, by = c("site", "year"))
}

# Fractional transects are 2018 extra lines, dropped on Hakai's instruction.
density_macro <- function() {
  density <- read_pkg(macro_pkg, "macro_density.csv") |>
    dplyr::mutate(
      date = if (all(is.na(date))) {
        date
      } else {
        dplyr::coalesce(date, min(date, na.rm = TRUE))
      },
      .by = c(period, site, transect, side)
    )
  stopifnot(!anyNA(density$date))
  density |>
    dplyr::filter(
      year_of(date) <= max_year,
      transect %% 1 == 0,
      !is.na(transect_length)
    ) |>
    dplyr::mutate(site = site_id(site))
}

# Edge plants (C_P_T "P") count half; transects are 2 m wide.
transects_macro <- function(density) {
  density |>
    dplyr::mutate(
      plant = dplyr::case_when(
        is.na(fronds_1m) | fronds_1m == 0 ~ 0,
        C_P_T %in% "P" ~ 0.5,
        .default = 1
      )
    ) |>
    dplyr::summarise(
      plants = round(sum(plant)),
      area = dplyr::first(transect_length) * 2,
      .by = c(site, date, transect)
    )
}

dives_macro <- function(transects) {
  transects |>
    dplyr::summarise(
      plants = sum(plants),
      lines = dplyr::n(),
      survey_area_m2 = sum(area),
      .by = c(site, date)
    ) |>
    dplyr::transmute(
      site,
      year = year_of(date),
      date_dive = date,
      plants,
      lines,
      survey_area_m2
    ) |>
    dplyr::arrange(site, year, date_dive)
}

# Plots HAK011 and HAK042 share one canopy map, so they are one site, HAK012,
# with two surveys a year, each identified by its plot.
site_macro <- function(plot) {
  dplyr::if_else(plot %in% c("HAK011", "HAK042"), "HAK012", plot)
}

# The census must match each survey's plant count, up to the rounding of each
# transect's half-counted edge plants.
census_macro <- function(density, transects, surveys) {
  census <- density |>
    dplyr::filter(!is.na(fronds_1m), fronds_1m >= 1) |>
    dplyr::semi_join(transects, by = c("site", "date", "transect")) |>
    dplyr::inner_join(
      dplyr::select(surveys, survey_id, site = plot, date = date_dive),
      by = c("site", "date")
    ) |>
    dplyr::transmute(
      survey_id,
      fronds = as.integer(fronds_1m),
      partial = C_P_T %in% "P"
    )
  check <- census |>
    dplyr::summarise(
      census = sum(dplyr::if_else(partial, 0.5, 1)),
      .by = survey_id
    ) |>
    dplyr::right_join(surveys, by = "survey_id") |>
    dplyr::mutate(census = dplyr::coalesce(census, 0))
  stopifnot(abs(check$census - check$plants) <= 0.5 * check$lines)
  census
}
