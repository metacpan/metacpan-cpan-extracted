# Regenerate the frozen table in t/t_test.edges.R.t:
#
#     Rscript t/t_test.edges.R.R
#
# and paste the output into that file's __DATA__ block.  Written with R 4.3.3
# (2024-02-29); R 4.6.2 (2026-10-29) prints the same bytes.  The test reads only the frozen literals; installing or testing
# Stats::LikeR needs no R.
#
# Every row is finite, so none depends on the handling of infinite values that
# R changed after 4.5.1 (PR#18901).
#
# Output columns, tab separated:
#   label  statistic  parameter  p.value  ci_lo  ci_hi  stderr  estimate(s)

options(digits = 17, warn = -1)

# m p e, meaning m * 2^e exactly; see t/t_test.tails.R.R for why.
num <- function(z) {
	if (z == 0) return("0p0")
	e <- max(floor(log2(abs(z))) - 52, -1074)	# -1074: a subnormal's exponent
	#log2() rounds up to the next integer just below a power of two
	while (z / 2^e != round(z / 2^e)) e <- e - 1
	sprintf("%.0fp%d", z / 2^e, e)
}

emit <- function(label, r)
	cat(label, vapply(c(r$statistic, r$parameter, r$p.value, r$conf.int,
	                    r$stderr, r$estimate), num, ""), sep = "\t", fill = 1000)

emit("124",            t.test(c(1, 2, 4)))
emit("124|357",        t.test(c(1, 2, 4), c(3, 5, 7)))
emit("124|357|pooled", t.test(c(1, 2, 4), c(3, 5, 7), var.equal = TRUE))
emit("4|24|pooled",    t.test(4, c(1, 2), var.equal = TRUE))
emit("24|4|pooled",    t.test(c(1, 2), 4, var.equal = TRUE))
emit("000|123",        t.test(c(0, 0, 0), c(1, 2, 3)))
emit("5679|000",       t.test(c(5, 6, 7, 9), c(0, 0, 0)))
emit("00|123",         t.test(c(0, 0), c(1, 2, 3)))
emit("0|123|pooled",   t.test(0, c(1, 2, 3), var.equal = TRUE))
emit("123|555",        t.test(c(1, 2, 3), c(5, 5, 5)))
emit("two pairs",      t.test(c(1, 2), c(3, 5), paired = TRUE))
emit("124|357|paired", t.test(c(1, 2, 4), c(3, 5, 8), paired = TRUE))
