# Reference values for t/TukeyHSD.missing.R.t.  Run
#
#   Rscript t/TukeyHSD.missing.R.R
#
# and paste the output over the body of reference().  Generated under R 4.6.2.
#
# TukeyHSD.Rd's example data, warpbreaks, with cells of one variable set to NA.
# Only the first factor of each model is printed for the unbalanced fits: R
# adjusts a later one for those before it, and TukeyHSD() here does not (see
# KNOWN DIVERGENCE in t/TukeyHSD.twoway.R.t).
options(digits = 17)
w <- data.frame(breaks = warpbreaks$breaks,
                wool = as.character(warpbreaks$wool),
                tension = as.character(warpbreaks$tension),
                x = c(-1, 2:54))
show <- function(name, fm, which) {
	h <- suppressWarnings(TukeyHSD(fm, which))
	cat(sprintf("\t'%s' => {\n", name))
	for (f in which) {
		m <- h[[f]]
		cat(sprintf("\t\t%s => [\n", f))
		for (i in seq_len(nrow(m)))
			cat(sprintf("\t\t\t['%s', %s],\n", rownames(m)[i], paste(format(m[i, ], digits = 17, trim = TRUE), collapse = ", ")))
		cat("\t\t],\n")
	}
	cat("\t},\n")
}
# one row of each wool:tension cell loses its wool: what is left is balanced
b <- w; b$wool[c(1, 10, 19, 28, 37, 46)] <- NA
show("balanced", aov(breaks ~ wool + tension, b), c("wool", "tension"))
u <- w; u$tension[c(1, 2, 3, 20, 40)] <- NA; u$breaks[41] <- NA
show("factor", aov(breaks ~ wool + tension, u), "wool")
v <- w; v$x[c(5, 6, 30)] <- NA
show("covariate", aov(breaks ~ wool + x, v), "wool")
show("log", suppressWarnings(aov(breaks ~ tension + log(x), v)), "tension")
