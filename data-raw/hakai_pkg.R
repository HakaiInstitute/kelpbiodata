nereo_pkg <- list(
  repo = "Nereocystis_kelp_canopy_productivity",
  tag = "v1.3.0"
)
macro_pkg <- list(
  repo = "Macrocystis_kelp_canopy_productivity",
  tag = "macrov1.4.0"
)

# Last year both species' packages cover.
max_year <- 2025L

download_dir <- file.path(tempdir(), "hakai")

read_pkg <- function(pkg, file, ...) {
  path <- file.path(download_dir, pkg$repo, pkg$tag, file)
  if (!file.exists(path)) {
    dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
    url <- stringr::str_c(
      "https://raw.githubusercontent.com/HakaiInstitute",
      pkg$repo,
      pkg$tag,
      "data",
      file,
      sep = "/"
    )
    utils::download.file(url, path, mode = "wb", quiet = TRUE)
  }
  readr::read_csv(
    path,
    na = c("", "NA", "na"),
    show_col_types = FALSE,
    progress = FALSE,
    ...
  )
}

year_of <- function(date) as.integer(format(date, "%Y"))
month_of <- function(date) as.integer(format(date, "%m"))

# A dive's survey id "<site or plot> <date>" as "<site or plot> <year>".
year_id <- function(id) stringr::str_remove(id, "-\\d{2}-\\d{2}$")

# No model has a month effect, so all data are limited to the peak season.
peak_months <- 7:8
