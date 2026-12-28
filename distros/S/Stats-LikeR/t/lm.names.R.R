# Generator for the frozen values in t/lm.names.R.t.
#
# Re-run with
#
#     Rscript t/lm.names.R.R > /tmp/lm.names.pl
#
# and paste the output over the block between the two "generated" lines of the
# .t file.  The test itself never runs this script, or R.  Produced with R 4.6.2.

options(digits = 17)
num <- function(v) paste0("[", paste(vapply(unname(v), function(x) if (is.na(x)) "undef" else sprintf("%.17g", x), ""), collapse = ", "), "]")
str <- function(v) paste0("[", paste0("'", v, "'", collapse = ", "), "]")

# mtcars with gear as the factor g (levels a, b, c), and hp under the name of
# the coefficient of its level b
d <- data.frame(y = mtcars$mpg, g = c("a", "b", "c")[mtcars$gear - 2], gb = mtcars$hp)
for (n in names(d)) cat(sprintf("$D{%s} = %s;\n", n, if (is.character(d[[n]])) str(d[[n]]) else num(d[[n]])))
m <- lm(y ~ g + gb, d)
stopifnot(identical(names(coef(m)), c("(Intercept)", "gb", "gc", "gb")))  # R gives both
cat(sprintf("$E{est} = %s; # Intercept, level b of g, level c of g, column gb\n", num(coef(m))))
cat(sprintf("$E{fitted} = %s;\n", num(fitted(m))))
a <- anova(m)
cat(sprintf("$E{ss} = { g => %.17g, gb => %.17g, Residuals => %.17g };\n", a[1, 2], a[2, 2], a[3, 2]))
cat(sprintf("$E{mean_b} = %.17g; # the mean of level b\n", mean(d$y[d$g == "b"])))
# car::vif() of the two terms: one minus R^2 of gb on g, inverted, whichever is
# asked, and the generalized VIF of g is the same determinant ratio
v <- 1 / (1 - summary(lm(gb ~ g, d))$r.squared)
cat(sprintf("$E{vif} = %.17g;\n", v))
