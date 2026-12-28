# Generator for the frozen values in t/lm.types.R.t.
#
# Re-run with
#
#     Rscript t/lm.types.R.R > /tmp/lm.types.pl
#
# and paste the output over the block between the two "generated" lines of the
# .t file.  The test itself never runs this script, or R.  Produced with R 4.6.2.

options(digits = 17)
num <- function(v) paste0("[", paste(sprintf("%.17g", unname(v)), collapse = ", "), "]")
str <- function(v) paste0("[", paste0("'", v, "'", collapse = ", "), "]")
name <- function(n) sub("^\\(Intercept\\)$", "Intercept", n)
emit <- function(key, m) {
  ct <- summary(m)$coefficients
  stopifnot(!anyNA(coef(m)))
  cat(sprintf("$E{%s} = {\n\tnames => %s,\n\test => %s,\n\tse => %s,\n\trank => %d, df => %d, rss => %.17g,\n};\n",
              key, str(name(names(coef(m)))), num(ct[, 1]), num(ct[, 2]), m$rank, m$df.residual, deviance(m)))
}

# read.csv() decides each column's type from all of its cells: one cell that is
# neither a number nor missing makes the column character, and lm() takes that
# for a factor.  An "NA" or a blank does not.
csv <- "y,mix,na,blank,w
21,4,6,110,2.62
22.8,4,4,93,2.32
21.4,6,NA,110,3.215
18.7,8,8,,3.44
18.1,6,6,105,3.46
14.3,8,8,245,3.57
24.4,rotary,4,62,3.19
22.8,4,4,95,3.15
19.2,6,6,123,3.44
17.8,rotary,6,123,3.44
16.4,8,8,180,4.07
17.3,8,NA,180,3.73"
d <- read.csv(text = csv)
stopifnot(is.character(d$mix), is.integer(d$na), is.integer(d$blank))
cat(sprintf("$CSV = '%s';\n", csv))
emit("mix",   lm(y ~ mix, d))
emit("mixw",  lm(y ~ mix * w, d))
emit("na",    lm(y ~ na, d))
emit("blank", lm(y ~ blank + w, d))
# the only text of mix in rows that y or w drops: the column is character still
e <- d; e$y[e$mix == "rotary"] <- NA
emit("drop",  lm(y ~ mix, e))
a <- anova(lm(y ~ mix + w, d))
cat(sprintf("$E{ss} = { mix => %.17g, w => %.17g, Residuals => %.17g };\n", a[1, 2], a[2, 2], a[3, 2]))
cat(sprintf("$E{pred} = %.17g; # y ~ mix * w at rotary, 3\n", predict(lm(y ~ mix * w, d), data.frame(mix = "rotary", w = 3))))
p <- glm(round(y) ~ mix + w, poisson, d, control = glm.control(epsilon = 1e-14))
cat(sprintf("$E{pois} = %s;\n", num(coef(p))))
