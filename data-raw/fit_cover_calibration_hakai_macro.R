# Build fit_cover_calibration_hakai_macro, a pre-fit Macrocystis cover
# calibration model on Hakai Institute data. Fitted with the default chains and
# draws, thinned by 2 and with adapt_delta 0.99 for sd_site to converge, to the
# wet biomass per m2 of the
# in situ surveys in data_in_situ_hakai_macro and
# data_size_census_hakai_macro (built by data-raw/data_hakai.R),
# predicted from fit_weight_hakai_macro and the size census.
# Reproducibility comes from the seeds.
#
# Requires kelpbio installed from GitHub at the commit the fit is for; the
# commit is saved as the fit's kelpbio_commit attribute. Re-run whenever
# kelpbio changes the model or the kb_fit object structure, the data change, or
# fit_weight_hakai_macro is rebuilt.
# Run from the package root:
#   Rscript data-raw/fit_cover_calibration_hakai_macro.R

source("data-raw/kelpbio_commit.R")
commit <- kelpbio_commit()

load("data/fit_weight_hakai_macro.rda")

load("data/data_in_situ_hakai_macro.rda")
load("data/data_size_census_hakai_macro.rda")

set.seed(42)
biomass <- kelpbio::kb_predict_biomass_in_situ(
  fit_weight_hakai_macro,
  data_size_census_hakai_macro,
  data_in_situ_hakai_macro,
  progress = "none"
)

fit_cover_calibration_hakai_macro <- kelpbio::kb_fit_cover_calibration_macro(
  biomass,
  control = list(adapt_delta = 0.99),
  nthin = 2L,
  progress = "bar",
  seed = 42L
)

attr(fit_cover_calibration_hakai_macro, "kelpbio_commit") <- commit

usethis::use_data(fit_cover_calibration_hakai_macro, overwrite = TRUE)
