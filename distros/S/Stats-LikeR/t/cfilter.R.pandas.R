## Generator for t/cfilter.R.pandas.t (R half).  Run with
##     Rscript t/cfilter.R.pandas.R
## Prints Perl literals: the frames, and per case the columns R keeps.
## R 4.6.2; dplyr for the select() cases (its version is printed).
##   - Filter(f, x) is src/library/base/R/funprog.R, documented in
##     src/library/base/man/funprog.Rd: it "applies the unary predicate function
##     f to each element of x, coercing to logical if necessary, and returns the
##     subset of x for which this gives true".  A data frame's elements are its
##     columns, so Filter(sd, df) is cfilter(\%df, keep => 'sd'), and
##     Filter(Negate(f), df), the Rd's own example, is remove => f.
##   - AQ is datasets::airquality[1:12, ], whose NAs are cfilter()'s undef.
##   - Z holds columns whose sd, mean, median, sum, min or max is exactly 0,
##     which is what makes each of those functions false as a predicate.
options(digits = 17)
suppressPackageStartupMessages(library(dplyr))
cat("#", R.version.string, "dplyr", as.character(packageVersion("dplyr")), "\n")
cell <- function(v) paste0("[", paste(ifelse(is.na(v), "undef", format(v, digits = 17, trim = TRUE, scientific = FALSE)), collapse = ", "), "]")
frame <- function(nm, d) {
  cat("my %", nm, " = (\n", sep = "")
  for (k in names(d)) cat("\t'", k, "' => ", cell(d[[k]]), ",\n", sep = "")
  cat(");\n")
}
kept <- function(x) paste0("[", paste0("'", sort(names(x), method = "radix"), "'", recycle0 = TRUE, collapse = ", "), "]")
case <- function(key, x) cat("\t'", key, "' => ", kept(x), ",\n", sep = "")
AQ <- datasets::airquality[1:12, ]
Z <- data.frame(const = c(3, 3, 3, 3), zero = c(0, 0, 0, 0), bal = c(-2, -1, 1, 2),
                low0 = c(0, 1, 5, 2), high0 = c(-4, 0, -1, -7), mid0 = c(-9, 0, 0, 1), up = c(1, 2, 4, 9))
frame("AQ", AQ); frame("Z", Z)

cat("my %FILTER = (\n")
for (nm in c("sd", "var", "mean", "median", "sum", "min", "max")) {
  f <- get(nm)
  case(paste("Z", nm, "keep"), Filter(f, Z))
  case(paste("Z", nm, "remove"), Filter(Negate(f), Z))
}
omit <- function(f) function(x) f(x[!is.na(x)])       # na => 'omit'
case("AQ sd > 5 omit", Filter(omit(function(x) sd(x) > 5), AQ))
case("AQ sd omit remove", Filter(Negate(omit(sd)), AQ))
case("AQ mean > 20 omit", Filter(omit(function(x) mean(x) > 20), AQ))
case("AQ length == 12 omit", Filter(omit(function(x) length(x) == 12), AQ))
case("AQ anyNA keep", Filter(anyNA, AQ))               # na => 'keep', the default
case("AQ anyNA remove", Filter(Negate(anyNA), AQ))
cat(");\n")

## against: each column with one other over their complete pairs
cat("# cor(col, AQ$Ozone or AQ$Temp, use = \"complete.obs\"), Month (constant) left out\n")
cat("my %COR = (\n")
A <- AQ[names(AQ) != "Month"]
for (ref in c("Ozone", "Temp")) {
  cat("\t'", ref, "' => { ", paste0("'", names(A), "' => ", sapply(A, function(x) format(cor(x, A[[ref]], use = "complete.obs"), digits = 17)), collapse = ", "), " },\n", sep = "")
  cat("\t'", ref, " n' => { ", paste0("'", names(A), "' => ", sapply(A, function(x) sum(complete.cases(x, A[[ref]]))), collapse = ", "), " },\n", sep = "")
}
cat(");\nmy %ABOVE = (\n")
for (ref in c("Ozone", "Temp")) for (r in c(0.3, 0.6))
  case(paste(ref, r), Filter(function(x) abs(cor(x, A[[ref]], use = "complete.obs")) > r, A))
## cor() itself as the predicate: orthogonal columns have a correlation of 0
O <- data.frame(a = c(-1, 1, -1, 1), b = c(-1, -1, 1, 1), c = c(-2, 2, -2, 2), d = c(1, -1, -1, 1))
case("cor with a", Filter(function(x) cor(x, O$a), O))
case("cor with d", Filter(function(x) cor(x, O$d), O))
cat(");\n"); frame("O", O)

## dplyr::select(), man/select.Rd: by name, by matches(), by where()
cat("my %SELECT = (\n")
case("all_of", select(AQ, all_of(c("Temp", "Day"))))
case("-all_of", select(AQ, -all_of(c("Temp", "Day"))))
case("all_of none", select(AQ, all_of(character(0))))
for (p in c("^S", "n", "\\.", "a", "^[MD]", "o|y$", "x")) {
  case(paste("matches", p), select(AQ, matches(p, ignore.case = FALSE)))
  case(paste("-matches", p), select(AQ, -matches(p, ignore.case = FALSE)))
}
case("where is mean > 10", select(AQ, where(function(x) mean(x, na.rm = TRUE) > 10)))
cat(");\n")
