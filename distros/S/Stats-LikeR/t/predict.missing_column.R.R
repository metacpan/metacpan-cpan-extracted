# Generator for the frozen values in t/predict.missing_column.R.t.
#
# Re-run with
#
#     Rscript t/predict.missing_column.R.R > /tmp/predict.pl
#
# and paste the output over the block between the two "generated" lines of the
# .t file.  The test itself never runs this script, or R.  Produced with R 4.6.2.

options(digits = 17)
num <- function(v) paste0("[", paste(ifelse(is.na(v), "undef", sprintf("%.17g", unname(v))), collapse = ", "), "]")
d <- ToothGrowth
d$n <- round(d$len)
d$z <- (0:59 * 7) %% 11 + 1
cat(sprintf("my @len = @{ %s };\n", num(d$len)))
# predict() of a frame with an NA in it gives NA there and leaves the other rows
# alone, as tests/reg-tests-1c.R has it for PR#16597
new <- data.frame(dose = c(0.75, 1, 1.5, 2), supp = c("VC", "OJ", "VC", "OJ"), z = c(2, 5, 7, 3))
fits <- list(
  "dose"        = lm(len ~ dose, d),
  "supp"        = lm(len ~ supp, d),
  "dose + supp" = lm(len ~ dose + supp, d),
  "dose * supp" = lm(len ~ dose * supp, d),
  "supp:dose"   = lm(len ~ supp:dose, d),
  # columns inside a call, in a product of numeric columns and in an offset
  "I(dose^2)"                 = lm(len ~ I(dose^2), d),
  "I(1e-1*dose+2.5)"          = lm(len ~ I(1e-1*dose+2.5), d),
  "log(dose) + supp"          = lm(len ~ log(dose) + supp, d),
  "sqrt(abs(z - dose))"       = lm(len ~ sqrt(abs(z - dose)), d),
  "dose:z"                    = lm(len ~ dose:z, d),
  "z:log(dose)"               = lm(len ~ z:log(dose), d),
  "supp:I(dose/z)"            = lm(len ~ supp:I(dose/z), d),
  "z + offset(dose)"          = lm(len ~ z + offset(dose), d),
  "supp + offset(z*log(dose))" = lm(len ~ supp + offset(z*log(dose)), d),
  "pois_offset" = glm(n ~ supp + offset(log(z)), poisson, d, control = glm.control(epsilon = 1e-14)),
  "pois"        = glm(n ~ dose + supp, poisson, d, control = glm.control(epsilon = 1e-14)))
cat("my %E = (\n")
for (k in names(fits)) {
  cat(sprintf("\t'%s' => {\n\t\tall => %s,\n", k, num(predict(fits[[k]], new, type = "response"))))
  for (v in intersect(c("dose", "supp", "z"), all.vars(formula(fits[[k]])))) {
    p <- sapply(1:4, function(i) { w <- new; w[i, v] <- NA; num(predict(fits[[k]], w, type = "response")) })
    cat(sprintf("\t\t%s => [\n%s\t\t],\n", v, paste0("\t\t\t", p, ",\n", collapse = "")))
  }
  cat("\t},\n")
}
cat(");\n")
