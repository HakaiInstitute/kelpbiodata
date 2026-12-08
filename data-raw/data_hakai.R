# Builds the Hakai datasets in data/ and their CSVs in data-raw/real/ (diff
# these to see what a source update changed; refit any fit whose CSV changed).
#
# To add a year of data: bump the release tags and max_year in
# data-raw/hakai_pkg.R, rerun
# data-raw/supplement_hakai.R for the new canopy and isotopes, then run
#   KELPBIODATA_SITE_KEY=<csv> Rscript data-raw/data_hakai.R
#
# Sites are written as IDs from the private site key (see data-raw/site_key.R).

source("data-raw/site_key.R")
source("data-raw/hakai_pkg.R")
source("data-raw/density_hakai.R")

read_supplement <- function(file, ...) {
  readr::read_csv(
    file.path("data-raw/supplement", file),
    show_col_types = FALSE,
    progress = FALSE,
    ...
  )
}

write_real <- function(data, name) {
  dir.create("data-raw/real", showWarnings = FALSE)
  readr::write_csv(
    data,
    file.path("data-raw/real", stringr::str_c(name, ".csv"))
  )
}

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
  dplyr::filter(
    !is.na(Sbulb_max),
    Sbulb_max > 0,
    !is.na(weight),
    weight > 0
  ) |>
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
  dplyr::filter(!is.na(Sbulb_max)) |>
  dplyr::select(dplyr::any_of(names(size_only_nereo)))

size_sample_hakai_nereo <- dplyr::bind_rows(
  size_only_nereo,
  size_tagged_nereo
) |>
  dplyr::mutate(date = as.Date(date)) |>
  dplyr::filter(
    year_of(date) <= max_year,
    !is.na(Sbulb_max),
    Sbulb_max > 1,
    month_of(date) %in% peak_months
  ) |>
  dplyr::transmute(
    diameter_mm = Sbulb_max,
    site = site_id(site),
    year = year_of(date)
  )

cbl_only_nereo <- cbl_only_nereo(size_sample_hakai_nereo)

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
    dry_ratio = dry_mass / wet_mass
  ) |>
  dplyr::filter(
    !is.na(wet_mass),
    !is.na(dry_mass),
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

reshape_wetdry <- function(data) {
  dplyr::transmute(
    data,
    wet_mass_g = round(wet_mass / 1000, 4),
    dry_mass_g = round(dry_mass / 1000, 4)
  )
}

wetdry_hakai_nereo <- wetdry_hakai |>
  dplyr::filter(species == "nereo") |>
  reshape_wetdry()

# Two 2016 batches with a suspected wet-weighing failure.
wetdry_hakai_macro <- wetdry_hakai |>
  dplyr::filter(species == "macro") |>
  dplyr::mutate(site = site_id(stringr::str_to_title(site))) |>
  dplyr::filter(
    !(site == "HAK036" & date == as.Date("2016-08-12")),
    !(site == "HAK040" & date == as.Date("2016-08-11"))
  ) |>
  reshape_wetdry()

# Carbon and nitrogen ----------------------------------------------------------

# Sample mass in mg, element mass in ug; implausible fractions are dropped.
isotopes_hakai <- read_supplement("isotopes_hakai.csv")

carbon_hakai <- function(taxon) {
  isotopes_hakai |>
    dplyr::filter(
      taxon_code == taxon,
      month_of(date_collected) %in% peak_months,
      amount_C / (weight * 1000) > 0.10,
      amount_C / (weight * 1000) < 0.50
    ) |>
    dplyr::transmute(sample_mass_mg = weight, carbon_mass_ug = amount_C)
}

nitrogen_hakai <- function(taxon) {
  isotopes_hakai |>
    dplyr::filter(
      taxon_code == taxon,
      month_of(date_collected) %in% peak_months,
      amount_N / (weight * 1000) > 0.002,
      amount_N / (weight * 1000) < 0.05
    ) |>
    dplyr::transmute(sample_mass_mg = weight, nitrogen_mass_ug = amount_N)
}

carbon_hakai_nereo <- carbon_hakai("NERL")
carbon_hakai_macro <- carbon_hakai("MACP")
nitrogen_hakai_nereo <- nitrogen_hakai("NERL")
nitrogen_hakai_macro <- nitrogen_hakai("MACP")

# Macrocystis weight -----------------------------------------------------------

# Weights are by whole frond before 2019 and by section from 2019. Rows noted
# "extra biomass for plant" add to the plant; "for the entire site" belong to
# no plant. 2014 plants were harvested at the surface only. As for Nereocystis,
# the outlier screen uses all dates.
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
    # Harvests at plot HAK042 belong to its site HAK012, as its surveys do.
    site = site_macro(site_id(site)),
    year = year_of(date)
  )

# In situ surveys --------------------------------------------------------------

dives_nereo <- dives_nereo()

survey_hakai_nereo <- pair_dives("nereo", dives_nereo) |>
  dplyr::anti_join(cbl_only_nereo, by = c("site", "year")) |>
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
stopifnot(!anyDuplicated(survey_hakai_nereo$survey_id))

density_macro <- density_macro()
transects_macro <- transects_macro(density_macro)
dives_macro <- dives_macro(transects_macro)

# Plots HAK011 and HAK042 are one site (site_macro()), with two surveys a
# year, each identified by its plot.
survey_hakai_macro <- pair_dives("macro", dives_macro) |>
  dplyr::transmute(
    survey_id = stringr::str_c(site, year, sep = " "),
    plot = site,
    site = site_macro(site),
    year,
    survey_area_m2,
    plot_area_m2,
    canopy_area_m2,
    canopy_tide_height_m = tide_height_m,
    date_dive,
    plants,
    lines
  )
stopifnot(!anyDuplicated(survey_hakai_macro$survey_id))

size_census_hakai_macro <- census_macro(
  density_macro,
  transects_macro,
  survey_hakai_macro
)

survey_hakai_macro <- dplyr::select(
  survey_hakai_macro,
  -plot,
  -date_dive,
  -plants,
  -lines
)

# Export -----------------------------------------------------------------------

as_reference <- function(data) {
  dplyr::mutate(data, dplyr::across(dplyr::any_of(c("site", "year")), factor))
}

data_weight_hakai_nereo <- as_reference(weight_hakai_nereo)
data_weight_hakai_macro <- as_reference(weight_hakai_macro)
data_size_sample_hakai_nereo <- as_reference(size_sample_hakai_nereo)
data_size_census_hakai_macro <- size_census_hakai_macro
data_in_situ_hakai_nereo <- as_reference(survey_hakai_nereo)
data_in_situ_hakai_macro <- as_reference(survey_hakai_macro)
data_wetdry_hakai_nereo <- wetdry_hakai_nereo
data_wetdry_hakai_macro <- wetdry_hakai_macro
data_carbon_hakai_nereo <- carbon_hakai_nereo
data_carbon_hakai_macro <- carbon_hakai_macro
data_nitrogen_hakai_nereo <- nitrogen_hakai_nereo
data_nitrogen_hakai_macro <- nitrogen_hakai_macro

write_real(data_weight_hakai_nereo, "weight_hakai_nereo")
write_real(data_weight_hakai_macro, "weight_hakai_macro")
write_real(data_size_sample_hakai_nereo, "size_sample_hakai_nereo")
write_real(data_size_census_hakai_macro, "size_census_hakai_macro")
write_real(data_in_situ_hakai_nereo, "in_situ_hakai_nereo")
write_real(data_in_situ_hakai_macro, "in_situ_hakai_macro")
write_real(data_wetdry_hakai_nereo, "wetdry_hakai_nereo")
write_real(data_wetdry_hakai_macro, "wetdry_hakai_macro")
write_real(data_carbon_hakai_nereo, "carbon_hakai_nereo")
write_real(data_carbon_hakai_macro, "carbon_hakai_macro")
write_real(data_nitrogen_hakai_nereo, "nitrogen_hakai_nereo")
write_real(data_nitrogen_hakai_macro, "nitrogen_hakai_macro")

usethis::use_data(
  data_weight_hakai_nereo,
  data_weight_hakai_macro,
  data_size_sample_hakai_nereo,
  data_size_census_hakai_macro,
  data_in_situ_hakai_nereo,
  data_in_situ_hakai_macro,
  data_wetdry_hakai_nereo,
  data_wetdry_hakai_macro,
  data_carbon_hakai_nereo,
  data_carbon_hakai_macro,
  data_nitrogen_hakai_nereo,
  data_nitrogen_hakai_macro,
  overwrite = TRUE
)
