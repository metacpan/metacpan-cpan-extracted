# Generator for the R rows of t/age_standardize.edges.R.mpmath.t.  Run with
#     Rscript t/age_standardize.edges.R.mpmath.R
# The Fay-Feuer interval in base R, written out exactly as in
# t/age_standardize.R.fayfeuer.R (see that file for the formulas and their
# provenance).  R 4.6.2.  Every input is a dyadic rational, so dsr, v and wm are
# exact at every NV width and only the gamma quantiles are computed.
# R gives 0 for the lower limits of tiny.c10 and tiny.c14, which are below the
# smallest double; the test takes every "tiny" lower limit from
# t/age_standardize.edges.R.mpmath.py instead, which agrees with R to 1e-14
# on the other four.
options(digits = 17)
emit <- function(name, count, pop, stdpop, cl = 0.95, per = 1, cl_src = format(cl, digits = 15)) {
	a <- 1 - cl
	w <- stdpop / sum(stdpop); rate <- count / pop
	dsr <- sum(w * rate); v <- sum(w^2 * count / pop^2); wm <- max(w / pop)
	lo <- qgamma(a / 2, shape = dsr^2 / v, scale = v / dsr)
	hi <- qgamma(1 - a / 2, shape = (dsr + wm)^2 / (v + wm^2), scale = (v + wm^2) / (dsr + wm))
	f <- function(x) format(x * per, digits = 17)
	g <- function(x) paste(sapply(x, format, digits = 17), collapse = ", ")
	cat(sprintf("\t[ '%s', [%s], [%s], [%s], %s, %s, %s, %s, %s, %s, %s ],\n", name,
		g(count), g(pop), g(stdpop), cl_src, format(per),
		f(sum(count) / sum(pop)), f(dsr), f(lo), f(hi), f(sqrt(v))))
}
# fractional expected counts: the gamma shape dsr^2 / v is below 1
emit("tiny.c4",    rep(2^-4, 2),  c(128, 128), c(1, 1))
emit("tiny.c7",    rep(2^-7, 2),  c(128, 128), c(1, 1))
emit("tiny.c10",   rep(2^-10, 2), c(128, 128), c(1, 1))
emit("tiny.c14",   rep(2^-14, 2), c(128, 128), c(1, 1))
emit("tiny.c6.cl", rep(2^-6, 2),  c(128, 128), c(1, 1), cl = 1 - 2^-20, cl_src = "1 - 2**-20")
emit("tiny.mixed", c(2^-8, 3 * 2^-8, 0), c(64, 128, 256), c(1, 1, 2), per = 1024)
# populations of 1 and below
emit("pop.frac",   c(1, 2), c(0.5, 0.25), c(1, 3))
emit("pop.one",    c(0, 1), c(1, 1), c(1, 1))
