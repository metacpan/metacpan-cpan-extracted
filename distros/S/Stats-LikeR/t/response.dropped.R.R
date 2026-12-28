# Generator for the frozen values in t/response.dropped.R.t.
#
# Re-run with
#
#     Rscript t/response.dropped.R.R > /tmp/response.pl
#
# and paste the output over the block between the two "generated" lines of the
# .t file.  The test itself never runs this script, or R.  Produced with R 4.6.2.

options(digits = 17)
num <- function(v) paste0("[", paste(sprintf("%.17g", unname(v)), collapse = ", "), "]")
str <- function(v) if (length(v)) paste0("[", paste0("'", v, "'", collapse = ", "), "]") else "[]"
name <- function(n) sub("^\\(Intercept\\)$", "Intercept", n)
d <- head(mtcars, 20)
d$am <- ifelse(d$am == 1, "man", "auto")
d <- d[c("mpg", "wt", "hp", "am", "carb")]
cat("%D = (\n")
for (k in names(d)) cat(sprintf("\t%s => %s,\n", k, if (is.character(d[[k]])) str(d[[k]]) else num(d[[k]])))
cat(");\n@L = (\n")
# fits f, and says whether R warned that the response was dropped
fit <- function(f) {
  dropped <- FALSE
  m <- withCallingHandlers(f(), warning = function(w) {
    if (grepl("^the response appeared on the right-hand side and was dropped$", conditionMessage(w))) dropped <<- TRUE
    invokeRestart("muffleWarning")
  })
  list(m = m, dropped = dropped)
}
for (f in c("mpg ~ mpg", "mpg ~ mpg + wt", "mpg ~ wt + mpg", "mpg ~ 0 + mpg + wt", "mpg ~ mpg + am - 1",
            "mpg ~ mpg + wt + am:hp", "mpg ~ wt * mpg", "mpg ~ mpg * am", "mpg ~ am * mpg - 1", "mpg ~ (mpg + wt + am)^2",
            "mpg ~ mpg + am + wt:mpg:am", "mpg ~ wt:mpg", "mpg ~ mpg * wt - mpg", "mpg ~ mpg:am", "mpg ~ I(mpg^2) + wt",
            "log(mpg) ~ mpg + wt", "log(mpg) ~ log(mpg) + wt", "log(mpg) ~ wt * log(mpg)", "I(mpg/2) ~ I(mpg/2) + wt",
            "mpg ~ mpg + wt + offset(hp/100)", "mpg ~ wt + offset(mpg)", "mpg ~ wt + hp")) {
  r <- fit(function() lm(as.formula(f), d))
  cat(sprintf("\t['%s', %d, %s, %s, %d],\n", f, r$dropped, str(name(names(coef(r$m)))), num(coef(r$m)), r$m$df.residual))
}
cat(");\n")
g <- fit(function() glm(carb ~ carb * am + wt, poisson, d, control = glm.control(epsilon = 1e-14)))$m
cat(sprintf("$E{glm} = [%s, %s];\n", str(name(names(coef(g)))), num(coef(g))))
a <- fit(function() anova(lm(mpg ~ mpg * am + wt, d)))$m
cat(sprintf("$E{anova} = [%s, %s, %s];\n", str(rownames(a)), num(a$Df), num(a$`Sum Sq`)))
