# Generator for the frozen values in t/glm.null_deviance.R.t.  Re-run with
#     Rscript t/glm.null_deviance.R.R
# and copy the output into %E there; the test never runs this script, or R.
# Produced with R 4.6.2.
x <- 1:8
one <- function(key, y, maxit) {
  m <- suppressWarnings(glm(y ~ x, family = poisson(), control = glm.control(maxit = maxit)))
  cat(sprintf("\t'%s' => [%.15g, %.15g],\n", key, m$deviance, m$null.deviance))
}
one("dip, 1 step", c(500, 0, 0, 0, 0, 0, 0, 400), 1)
one("spike, 1 step", c(0, 0, 0, 0, 0, 0, 0, 1000), 1)
one("spike, 4 steps", c(0, 0, 0, 0, 0, 0, 0, 1000), 4)
