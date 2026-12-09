# Refit any fit whose CSV in data-raw/real/ changed. The dives_*.csv files are
# the every-dive tables the workbooks are built from.
#
# To add a year of data: bump the release tags and max_year in
# data-raw/hakai_pkg.R, rerun data-raw/supplement_hakai.R, then run
#   KELPBIODATA_SITE_KEY=<csv> Rscript data-raw/data_hakai.R

source("data-raw/site_key.R")
source("data-raw/hakai_pkg.R")

drop_outliers <- function(data, weight, predictor) {
  fit <- stats::lm(
    stats::as.formula(stringr::str_glue(
      "log({weight}) ~ poly(log({predictor}), 2)"
    )),
    data = data
  )
  data[abs(stats::rstandard(fit)) <= 4, ]
}

# Nereocystis weight -----------------------------------------------------------

# The outlier screen uses all dates; harvests outside the peak season are
# dropped after.
weight_hakai_nereo <- read_pkg(nereo_pkg, "nereo_harvest.csv") |>
  dplyr::filter(year_of(date) <= max_year) |>
  dplyr::mutate(weight = stipeW + bladeW) |>
  dplyr::filter(Sbulb_max > 0, weight > 0) |>
  drop_outliers("weight", "Sbulb_max") |>
  dplyr::filter(month_of(date) %in% peak_months) |>
  dplyr::transmute(
    diameter_mm = Sbulb_max,
    weight_kg = round(weight, 3),
    site = site_id(site),
    year = year_of(date)
  )

# Nereocystis size -------------------------------------------------------------

# Diameters <= 1 mm are placeholders.
size_only_nereo <- read_pkg(nereo_pkg, "nereo_size.csv")
size_tagged_nereo <- read_pkg(nereo_pkg, "metrics_long.csv") |>
  dplyr::select(dplyr::any_of(names(size_only_nereo)))

size_sample_hakai_nereo <- dplyr::bind_rows(
  size_only_nereo,
  size_tagged_nereo
) |>
  dplyr::mutate(date = as.Date(date)) |>
  dplyr::filter(
    year_of(date) <= max_year,
    Sbulb_max > 1,
    month_of(date) %in% peak_months
  ) |>
  dplyr::transmute(
    diameter_mm = Sbulb_max,
    site = site_id(site),
    year = year_of(date)
  )

# Site-years sized only by cumulative blade length, which kelpbio cannot use.
cbl_only_nereo <- read_pkg(nereo_pkg, "nereo_metrics.csv") |>
  dplyr::mutate(date = as.Date(date1)) |>
  dplyr::filter(year_of(date) <= max_year, bladeL1 > 0) |>
  dplyr::distinct(site = site_id(site), year = year_of(date)) |>
  dplyr::anti_join(size_sample_hakai_nereo, by = c("site", "year"))

# Wet/dry ----------------------------------------------------------------------

# Tray masses are in mg. Suspect wet masses are flagged by text in tray_wet or
# the comment "wrong wet weight?"; check new releases for other flags. Trays
# with a comment naming the Griswold lab were weighed on another lab's scale
# and are dropped.
wetdry_hakai <- read_pkg(
  macro_pkg,
  "macro_wetdry.csv",
  col_types = readr::cols(tray_wet = readr::col_character())
) |>
  dplyr::mutate(
    tray_wet = dplyr::if_else(
      stringr::str_detect(tray_wet, "^-?[0-9]+(\\.[0-9]+)?$") &
        !stringr::str_detect(
          dplyr::coalesce(comments, ""),
          stringr::regex("wrong wet weight", ignore_case = TRUE)
        ),
      tray_wet,
      NA_character_
    ),
    wet_mass = as.numeric(tray_wet) - tray,
    dry_mass = tray_dry - tray,
    dry_ratio = dry_mass / wet_mass,
    wet_mass_g = round(wet_mass / 1000, 4),
    dry_mass_g = round(dry_mass / 1000, 4)
  ) |>
  dplyr::filter(
    month_of(date) %in% peak_months,
    wet_mass > 0,
    dry_mass > 0,
    !stringr::str_detect(
      dplyr::coalesce(comments, ""),
      stringr::regex("griswold", ignore_case = TRUE)
    ),
    dry_ratio > 0.02,
    dry_ratio < 0.5
  )

wetdry_hakai_nereo <- wetdry_hakai |>
  dplyr::filter(species == "nereo") |>
  dplyr::select(wet_mass_g, dry_mass_g)

# Two 2016 batches with a suspected wet-weighing failure.
wetdry_hakai_macro <- wetdry_hakai |>
  dplyr::filter(species == "macro") |>
  dplyr::mutate(site = site_id(stringr::str_to_title(site))) |>
  dplyr::filter(
    !(site == "HAK036" & date == as.Date("2016-08-12")),
    !(site == "HAK040" & date == as.Date("2016-08-11"))
  ) |>
  dplyr::select(wet_mass_g, dry_mass_g)

# Carbon and nitrogen ----------------------------------------------------------

isotopes_hakai <- readr::read_csv(
  "data-raw/supplement/isotopes_hakai.csv",
  show_col_types = FALSE,
  progress = FALSE
)

# Samples with an implausible mass fraction (between `lower` and `upper`) of
# the element are dropped.
element_hakai <- function(taxon, element, amount, lower, upper) {
  isotopes_hakai |>
    dplyr::mutate(fraction = .data[[amount]] / (weight * 1000)) |>
    dplyr::filter(
      taxon_code == taxon,
      month_of(date_collected) %in% peak_months,
      fraction > lower,
      fraction < upper
    ) |>
    dplyr::transmute(
      sample_mass_mg = weight,
      "{element}_mass_ug" := .data[[amount]]
    )
}

carbon_hakai_nereo <- element_hakai("NERL", "carbon", "amount_C", 0.10, 0.50)
carbon_hakai_macro <- element_hakai("MACP", "carbon", "amount_C", 0.10, 0.50)
nitrogen_hakai_nereo <- element_hakai(
  "NERL",
  "nitrogen",
  "amount_N",
  0.002,
  0.05
)
nitrogen_hakai_macro <- element_hakai(
  "MACP",
  "nitrogen",
  "amount_N",
  0.002,
  0.05
)

# Macrocystis weight -----------------------------------------------------------

# Weights are by whole frond before 2019 and by section from 2019. Rows noted
# "extra biomass for plant" add to the plant; "for the entire site" belong to
# no plant. 2014 plants were harvested at the surface only.
harvest_macro <- read_pkg(macro_pkg, "macro_harvest.csv") |>
  dplyr::filter(year_of(date) != 2014) |>
  dplyr::mutate(
    extra_plant = stringr::str_detect(
      dplyr::coalesce(Notes, ""),
      stringr::regex("extra biomass for plant", ignore_case = TRUE)
    ),
    extra_site = stringr::str_detect(
      dplyr::coalesce(Notes, ""),
      stringr::regex("extra biomass for the entire site", ignore_case = TRUE)
    )
  )

plant_fronds_macro <- harvest_macro |>
  dplyr::filter(!extra_plant, !extra_site) |>
  dplyr::mutate(
    biomass = dplyr::coalesce(frond_weight, 0) +
      dplyr::coalesce(section_weight, 0)
  ) |>
  dplyr::filter(biomass > 0) |>
  dplyr::summarise(
    fronds = dplyr::n_distinct(frond),
    weight_fronds = sum(biomass),
    .by = c(site, date, tag)
  )

plant_extra_macro <- harvest_macro |>
  dplyr::filter(extra_plant, !is.na(frond_weight)) |>
  dplyr::summarise(weight_extra = sum(frond_weight), .by = c(site, date, tag))

weight_hakai_macro <- plant_fronds_macro |>
  dplyr::left_join(plant_extra_macro, by = c("site", "date", "tag")) |>
  dplyr::mutate(
    weight = weight_fronds + dplyr::coalesce(weight_extra, 0)
  ) |>
  dplyr::filter(fronds >= 1, weight > 0) |>
  dplyr::arrange(site, date, tag) |>
  drop_outliers("weight", "fronds") |>
  dplyr::filter(month_of(date) %in% peak_months) |>
  dplyr::transmute(
    fronds = as.integer(fronds),
    weight_kg = round(weight, 3),
    site = site_id(site),
    year = year_of(date)
  )

# In situ surveys --------------------------------------------------------------

# Each peak-season plot canopy map is paired with the nearest dive of its plot
# and year, of any month, within 21 days; the dive takes the map's canopy.
# Calibration dives must be in the peak season, as all other data are.
plot_maps <- readr::read_csv(
  "data-raw/supplement/plot_canopy_hakai.csv",
  show_col_types = FALSE,
  progress = FALSE
) |>
  dplyr::filter(month_of(date_drone) %in% peak_months) |>
  dplyr::mutate(year = as.integer(year))
stopifnot(!anyDuplicated(plot_maps[c("species", "site", "year")]))

pair_maps <- function(dives, species) {
  paired <- dives |>
    dplyr::inner_join(
      dplyr::filter(plot_maps, species == .env$species),
      by = c("site", "year")
    ) |>
    dplyr::mutate(lag_days = abs(as.numeric(date_dive - date_drone))) |>
    dplyr::slice_min(lag_days, n = 1, with_ties = FALSE, by = c(site, year)) |>
    dplyr::filter(lag_days <= 21)
  stopifnot(all(month_of(paired$date_dive) %in% peak_months))
  paired <- dplyr::select(
    paired,
    site,
    date_dive,
    plot_area_m2,
    canopy_area_m2,
    canopy_tide_height_m = tide_height_m
  )
  dplyr::left_join(dives, paired, by = c("site", "date_dive"))
}

# Every dive of any month, written for the workbooks (data-raw/workbook_hakai.R),
# with survey ids "<site or plot> <date>". In 2018 some Nereocystis transects
# were surveyed twice, by side and again without a side; the pass without a
# side is dropped.
dives_hakai_nereo <- read_pkg(nereo_pkg, "nereo_density.csv") |>
  dplyr::filter(year_of(date) <= max_year) |>
  dplyr::filter(
    !(is.na(side) & !all(is.na(side))),
    .by = c(site, date, transect)
  ) |>
  dplyr::summarise(
    survey_area_m2 = sum(area, na.rm = TRUE),
    plants = as.integer(sum(stipeD, na.rm = TRUE)),
    .by = c(site, date)
  ) |>
  dplyr::transmute(
    site = site_id(site),
    year = year_of(date),
    date_dive = date,
    survey_area_m2,
    plants
  ) |>
  dplyr::arrange(site, date_dive) |>
  pair_maps("nereo") |>
  dplyr::mutate(
    survey_id = stringr::str_c(site, date_dive, sep = " "),
    .before = 1
  )

# Fractional transects are 2018 extra lines, dropped on Hakai's instruction.
density_macro <- read_pkg(macro_pkg, "macro_density.csv") |>
  dplyr::mutate(
    date = if (all(is.na(date))) {
      date
    } else {
      dplyr::coalesce(date, min(date, na.rm = TRUE))
    },
    .by = c(period, site, transect, side)
  )
stopifnot(!anyNA(density_macro$date))
density_macro <- density_macro |>
  dplyr::filter(
    year_of(date) <= max_year,
    transect %% 1 == 0,
    !is.na(transect_length)
  ) |>
  dplyr::mutate(site = site_id(site))

# Transects are 2 m wide. Plots HAK011 and HAK042 share one canopy map, so they
# are one site, HAK012, with two surveys a year, each identified by its plot.
dives_hakai_macro <- density_macro |>
  dplyr::summarise(
    area = dplyr::first(transect_length) * 2,
    .by = c(site, date, transect)
  ) |>
  dplyr::summarise(survey_area_m2 = sum(area), .by = c(site, date)) |>
  dplyr::transmute(
    site,
    year = year_of(date),
    date_dive = date,
    survey_area_m2
  ) |>
  dplyr::arrange(site, date_dive) |>
  pair_maps("macro") |>
  dplyr::mutate(
    survey_id = stringr::str_c(site, date_dive, sep = " "),
    .before = 1
  ) |>
  dplyr::mutate(
    plot = site,
    site = dplyr::if_else(plot %in% c("HAK011", "HAK042"), "HAK012", plot)
  )

# Each counted plant with its fronds reaching 1 m; `partial` marks edge plants
# (C_P_T "P").
census_hakai_macro <- density_macro |>
  dplyr::filter(fronds_1m >= 1) |>
  dplyr::transmute(
    survey_id = stringr::str_c(site, date, sep = " "),
    fronds = as.integer(fronds_1m),
    partial = C_P_T %in% "P"
  )

# The cover calibration surveys: the peak-season dives with a map, one per site
# or plot and year, with survey ids "<site or plot> <year>" (year_id()).
calibration_dives <- function(dives) {
  dplyr::filter(
    dives,
    month_of(date_dive) %in% peak_months,
    !is.na(canopy_area_m2)
  )
}

survey_hakai_nereo <- calibration_dives(dives_hakai_nereo) |>
  dplyr::anti_join(cbl_only_nereo, by = c("site", "year")) |>
  dplyr::mutate(survey_id = year_id(survey_id)) |>
  dplyr::select(-date_dive)

calibration_macro <- calibration_dives(dives_hakai_macro)
survey_hakai_macro <- calibration_macro |>
  dplyr::arrange(plot, year) |>
  dplyr::mutate(survey_id = year_id(survey_id)) |>
  dplyr::select(-date_dive, -plot)
size_census_hakai_macro <- census_hakai_macro |>
  dplyr::filter(survey_id %in% calibration_macro$survey_id) |>
  dplyr::mutate(survey_id = year_id(survey_id))

# Export -----------------------------------------------------------------------

datasets <- list(
  weight_hakai_nereo = weight_hakai_nereo,
  weight_hakai_macro = weight_hakai_macro,
  size_sample_hakai_nereo = size_sample_hakai_nereo,
  size_census_hakai_macro = size_census_hakai_macro,
  in_situ_hakai_nereo = survey_hakai_nereo,
  in_situ_hakai_macro = survey_hakai_macro,
  wetdry_hakai_nereo = wetdry_hakai_nereo,
  wetdry_hakai_macro = wetdry_hakai_macro,
  carbon_hakai_nereo = carbon_hakai_nereo,
  carbon_hakai_macro = carbon_hakai_macro,
  nitrogen_hakai_nereo = nitrogen_hakai_nereo,
  nitrogen_hakai_macro = nitrogen_hakai_macro
)
datasets <- lapply(datasets, function(data) {
  dplyr::mutate(data, dplyr::across(dplyr::any_of(c("site", "year")), factor))
})
real <- c(
  datasets,
  list(
    dives_hakai_nereo = dives_hakai_nereo,
    dives_hakai_macro = dives_hakai_macro,
    dives_census_hakai_macro = census_hakai_macro
  )
)
for (name in names(real)) {
  readr::write_csv(
    real[[name]],
    file.path("data-raw/real", stringr::str_c(name, ".csv"))
  )
}

names(datasets) <- stringr::str_c("data_", names(datasets))
list2env(datasets, environment())
do.call(
  usethis::use_data,
  c(lapply(names(datasets), as.name), overwrite = TRUE)
)
