#!/usr/bin/env bash
set -euo pipefail

image=${1:-klimahistorie:local}
name="klimahistorie-sass-test-$$"
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# No host ports, database credentials or access to application networks.
docker run -d --name "$name" --network none --no-healthcheck "$image" >/dev/null
ready=false
for attempt in $(seq 1 60); do
  if docker exec "$name" Rscript --vanilla /opt/docker/healthcheck.R >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  docker logs "$name"
  exit 1
fi

docker exec -i "$name" Rscript --vanilla - <<'RSCRIPT'
cat("Versions: ")
for (pkg in c("shiny", "bslib", "sass")) {
  cat(pkg, as.character(packageVersion(pkg)), " ")
}
cat("\n")
request <- function() {
  connection <- url("http://127.0.0.1:3838/", open = "rb")
  on.exit(close(connection))
  html <- paste(readLines(connection, warn = FALSE), collapse = "\n")
  stopifnot(grepl("Klimahistorie.de", html, fixed = TRUE))
}
snapshot <- function() {
  directories <- list.dirs("/tmp", recursive = TRUE)
  cache <- directories[basename(directories) == "sass-cache"]
  stopifnot(length(cache) >= 1L)
  files <- unique(unlist(lapply(cache, list.files, recursive = TRUE,
                               full.names = TRUE, all.files = TRUE)))
  c(bslib_dirs = sum(grepl("^bslib-", basename(directories))),
    cache_files = length(files), cache_bytes = sum(file.info(files)$size, na.rm = TRUE))
}
for (i in seq_len(3)) request()
before <- snapshot()
for (i in seq_len(30)) request()
after <- snapshot()
print(rbind(before = before, after = after))
stopifnot(identical(before, after), before[["cache_files"]] > 0)
RSCRIPT
