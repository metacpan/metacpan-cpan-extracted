# Generator for the frozen data and expected values in t/lm.fixes.R.t.
#
# Re-run with
#
#     Rscript t/lm.fixes.R.R > /tmp/lm.fixes.pl
#
# and paste the output over the block between the two "generated" lines of the
# .t file.  The test itself never runs this script, or R.
#
# Produced with R 4.6.2 and its MASS (for Cars93).  The header of the .t file
# says which of R's own tests each case comes from.

options(digits = 17)
suppressWarnings(suppressMessages(library(MASS)))

fmt1 <- function(v) {
  if (is.na(v)) return("undef")
  if (is.character(v)) return(paste0("'", v, "'"))
  for (d in 1:17) { s <- sprintf(paste0("%.", d, "g"), v); if (as.numeric(s) == v) return(s) }
  s
}
lst <- function(x) paste0("[", paste(vapply(x, fmt1, ""), collapse = ", "), "]")
frame <- function(key, d) {
  cat(sprintf("$D{%s} = {\n", key))
  for (n in names(d)) {
    v <- d[[n]]
    cat(sprintf("\t'%s' => %s,\n", n, lst(if (is.factor(v)) as.character(v) else v)))
  }
  cat("};\n")
}
# lm() keeps the formula's spelling, without spaces; R deparses it with them
name <- function(n) gsub(" ", "", sub("^\\(Intercept\\)$", "Intercept", n))
emit <- function(key, fit) {
  s  <- suppressWarnings(summary(fit))
  cf <- coef(fit)
  ct <- s$coefficients
  col <- function(j) vapply(names(cf), function(n) if (n %in% rownames(ct)) ct[n, j] else NA, 0)
  cat(sprintf("$E{%s} = {\n", key))
  cat(sprintf("\tnames => %s,\n", lst(as.character(name(names(cf))))))
  cat(sprintf("\test => %s,\n", lst(unname(cf))))
  cat(sprintf("\tse => %s,\n", lst(unname(col(2)))))
  cat(sprintf("\tt => %s,\n", lst(unname(col(3)))))
  cat(sprintf("\tp => %s,\n", lst(unname(col(4)))))
  if (!inherits(fit, "glm")) cat(sprintf("\tr2 => %s,\n", fmt1(s$r.squared)))
  cat(sprintf("\trank => %d, df => %d, rss => %s,\n};\n", fit$rank, fit$df.residual, fmt1(deviance(fit))))
}
ss <- function(key, a) cat(sprintf("$E{%s} = { %s };\n", key,
  paste(sprintf("'%s' => %s", trimws(rownames(a)), vapply(a[["Sum Sq"]], fmt1, "")), collapse = ", ")))
chr <- function(d) { for (n in names(d)) if (is.factor(d[[n]])) d[[n]] <- as.character(d[[n]]); d }

cars93 <- chr(Cars93[c("MPG.city", "Weight", "Cylinders", "Type", "EngineSize", "DriveTrain")])
frame("cars93", cars93)
emit("cars93", lm(1000/MPG.city ~ Weight + Cylinders + Type + EngineSize + DriveTrain, data = cars93))

set.seed(1)
cube <- data.frame(x = sort(runif(20))); cube$y <- (2*cube$x^(1/3) + rnorm(20)/16)^3
frame("cube", cube)
emit("cube", lm(I(y ^ (1/3)) ~ I(x ^ (1/3)), cube))

mt <- mtcars[c("mpg", "disp", "hp", "drat", "wt", "qsec", "am")]
mt$cyl <- paste0("c", mtcars$cyl); mt$gear <- paste0("g", mtcars$gear)
frame("mt", mt)
emit("minus",  lm(mpg - qsec ~ wt, mt))
emit("neg",    lm(-mpg ~ wt, mt))
emit("twice",  lm(2 * mpg ~ wt, mt))
emit("square", lm(mpg^2 ~ wt, mt))
emit("half",   lm(mpg/2 ~ hp + wt, mt))
ss("half_aov", anova(lm(mpg/2 ~ hp + wt, mt)))
emit("two",    lm(mpg ~ hp + wt, mt))
emit("ic_I",   lm(mpg ~ hp + I(wt), mt))
emit("ic_x",   lm(mpg ~ hp + hp:wt, mt))
emit("ic_no",  lm(mpg ~ 0 + I(wt), mt))
emit("ic_f",   lm(mpg ~ wt + gear, mt))
emit("funs",   lm(mpg ~ log2(disp) + log10(hp) + log1p(am) + abs(qsec), mt))
emit("sqrt0",  lm(mpg ~ sqrt(am) + exp(drat), mt))
emit("nums",   lm(mpg ~ I(1e-3*disp) + I(1.5e+2*wt) + I(.09*hp) + I((qsec+drat)*2), mt))
emit("numE",   lm(mpg ~ I(2.5E-1*qsec) + I(1e2/hp), mt))
emit("cells",  lm(mpg ~ cyl*gear*wt, mt))
emit("cells2", lm(mpg ~ cyl + gear + cyl:gear:wt, mt))
emit("power",  lm(mpg ~ (wt + hp)^10, mt))
emit("dash1",  lm(mpg ~ gear + hp + wt, mt))
emit("dash2",  lm(mpg ~ wt - hp, mt))
emit("in_lhs", lm(log(qsec) ~ drat + hp, mt))
emit("off0",   lm(mpg ~ wt + offset(hp/10) + offset(-disp) + offset(qsec), mt))

emit("cars",     lm(dist ~ speed, cars))
frame("cars", cars)
# the slope times the scale: perl 5.10.1 and 5.18.4 misread literals near 1e-301
cat(sprintf("$E{cars_far} = { %s };\n", paste(vapply(c(520, 1000, -520, -1000), function(k)
  sprintf("%d => %s", k, lst(unname(coef(lm(dist ~ I(speed * 2^k), cars))) * c(1, 2^k))), ""), collapse = ", ")))
ss("cars_aov0", anova(lm(dist ~ 0 + speed, cars)))
# one value past the square root of the largest double, in the first row; divided
# by 2^600 here, which moves no residual
emit("giant", lm(dist ~ I(c(2^600, speed[-1]) / 2^600), cars))
ss("cars_aov", anova(lm(dist ~ speed, cars)))
b <- glm(I(dist > 40) ~ speed, binomial, cars, control = glm.control(epsilon = 1e-14))
emit("cars_bin", b)

frame("swiss", swiss)
swiss1 <- swiss; swiss1$Catholic[1] <- NA; swiss1$Examination[3] <- NA
emit("swiss", lm(Fertility ~ ., data = swiss1))
emit("swiss_all", lm(Fertility ~ ., data = swiss))

# tests/reg-tests-2.R, "formula with no intercept, 2002-07-22"
uv <- data.frame(U = letters[gl(3, 6, 18)], V = letters[gl(3, 2, 18)], A = rep(c(0, 1), 9), B = rep(c(1, 0), 9))
set.seed(1); uv$y <- rnorm(18)
frame("uv", uv)
emit("uv1", lm(y ~ A:U + A:V - 1, uv))
emit("uv2", lm(y ~ (A + B) : (U + V) - 1, uv))

# tests/reg-tests-1d.R, PR#17313
dd <- data.frame(x1 = LETTERS[c(1,2,3, 1,2,3, 1,2,3)], x2 = letters[c(1,2,1, 2,1,1, 1,2,1)], y = 1:9)
frame("dd", dd)
emit("dd", lm(y ~ x1*x2, data = dd))

# tests/reg-tests-2.R, "examples of 0-rank models, some empty, some rank-deficient"
set.seed(1); z0 <- data.frame(y = rnorm(10), x = rep(0, 10))
frame("z0", z0)
emit("z0_x", lm(y ~ x + 0, z0))
cat(sprintf("$E{z0} = %s;\n", fmt1(deviance(lm(y ~ 0, z0)))))

# airquality has its own missing values; k and m are added: k starts with a
# missing value and then a level that is no number before one that is, k2 with a
# level that is no number and then ones that are, and m's
# level "only" is held by row 5 alone, where Ozone and Solar.R are missing
aq <- airquality[1:60, c("Ozone", "Solar.R", "Wind", "Temp")]
aq$k <- rep(c("10", "ten", "10", "2", "ten", "2", "10"), length.out = 60); aq$k[1] <- NA
aq$k2 <- rep(c("ten", "10", "2", "2", "10"), length.out = 60)
aq$m <- paste0("m", airquality$Month[1:60]); aq$m[5] <- "only"; aq$m[seq(2, 60, 7)] <- "m7"
frame("aq", aq)
emit("aq_k",   lm(Temp ~ k + Wind, aq))
emit("aq_k2",  lm(Temp ~ k2 * Wind, aq))
emit("aq_off", lm(Temp ~ Wind + offset(Ozone/10), aq))
emit("aq_m",   lm(Temp ~ Solar.R + m, aq))
emit("aq_mo",  lm(Temp ~ Wind + m + offset(Ozone), aq))

# more than 64 variables: v1 .. v70, g and h over 120 rows, from the generator
# the test has too, s = 171 s mod 30269
s <- 5; u <- function() { s <<- (171 * s) %% 30269; s }
many <- as.data.frame(matrix(0, 120, 70)); names(many) <- paste0("v", 1:70)
many$g <- ""; many$h <- ""; many$y <- 0
for (i in 1:120) {
  for (j in 1:70) many[i, j] <- (u() %% 1000)/8
  many$g[i] <- c("a", "b", "c")[1 + u() %% 3]; many$h[i] <- c("u", "v")[1 + u() %% 2]; many$y[i] <- (u() %% 1000)/8
}
v <- paste0("v", 1:70, collapse = " + ")
for (k in 1:3) {
  f <- c("+ g*h", "+ g:h", "+ v69:g + v3:g:h - 1")[k]
  m <- lm(as.formula(paste("y ~", v, f)), many)
  n <- names(coef(m))[-(1:70)]; n <- n[!grepl("^v70$", n)]
  cat(sprintf("$E{many%d} = { rank => %d, rss => %s, names => %s, est => %s };\n", k, m$rank, fmt1(deviance(m)),
              lst(as.character(name(n))), lst(unname(coef(m)[n]))))
}

cat(sprintf("$E{many_rss} = %s;\n", lst(vapply(1:20, function(k)
  deviance(lm(as.formula(paste("y ~", paste0("v", 1:k, collapse = "+"))), many)), 0))))

# Nearly collinear: R fits the same rows with x less its origin, where nothing
# is close to collinear.  The residuals, R^2 and the df do not depend on the origin.
near <- function(key, d, o, f) {
  frame(key, d)
  d0 <- d; d0$x <- round(d$x - o, 3); m <- lm(f, d0)
  cat(sprintf("$E{%s} = { rss => %s, r2 => %s, rank => %d };\n", key, fmt1(deviance(m)), fmt1(summary(m)$r.squared), m$rank))
}
near("near1", data.frame(
  g = strsplit("ccbacccbcacc", "")[[1]], k = strsplit("MNMNLNNNLNNN", "")[[1]],
  x = 1e6 + c(.701, .354, -.473, .788, -.266, -.042, -.694, 1.013, .065, 2.198, .664, -.095),
  y = c(2.809, 3.595, 4.191, .598, 2.261, 2.658, 2.458, 2.336, .881, 2.276, 1.667, 1.452)), 1e6, y ~ x*g*k)
near("near2", data.frame(
  g = strsplit("abbabbbcbccbcaccbaba", "")[[1]], v = c(3, 4, 5, 5, 1, 2, 5, 3, 3, 2, 4, 4, 5, 4, 5, 1, 1, 4, 5, 1),
  w = c(1.152, 2.735, 1.779, 10.403, 1.007, .833, 1.805, .765, 4.694, .249, 2.85, 1.308, 5.21, 1.595, .744, 5.812, .949, 1.034, .485, 1.383),
  x = 1e5 + c(-.286, .663, 2.487, -.924, -.318, -1.313, -.975, -.07, .495, 1.528, .32, .073, -2.344, -1.178, 1.594, -2.352, .577, -.372, .87, 1.665),
  y = c(3.251, 2.94, 2.468, 1.567, 1.855, 3.289, 2.262, 2.631, 3.583, 1.98, 4.162, 1.324, 2.388, .409, .923, 3.752, .436, 1.874, 4.52, .599)), 1e5, y ~ x*v*g*w)
near("jd1", data.frame(
  x = 2.46e6 + c(2.944, 1.186, 1.365, 1.527, 2.283, 1.735, 1.364, 2.538, 2.276, 1.434, 0.447, 1.022, 0.21, 2.835, 0.673, 3.079, 2.594, 0.414),
  w = c(2.39, 1.72, 1.21, 0.79, 0.26, 0.54, 1.82, 2.93, 1.72, 2.05, 2.59, 0.72, 2.78, 1.55, 2.53, 2.5, 0.96, 1.61),
  y = c(5.18, 2.87, 4.43, 3.76, 4.48, 4.57, 3.19, 5.25, 4.12, 3.59, 2.8, 2.81, 3.06, 4.59, 2.54, 5.04, 4.6, 2.99),
  g = strsplit("cbbbbbbcacbbccabcc", "")[[1]]), 2.46e6, y ~ x*g*w)
near("jd2", data.frame(
  x = 2.46e6 + c(1.887, 3.754, 2.077, 3.113, 1.489, 0.626, 2.803, 1.275, 3.865, 1.805, 3.984, 0.046, 2.26, 2.276, 0.729, 1.074, 2.113, 1.618),
  w = c(1.66, 1.91, 2.3, 2, 2.12, 2.52, 1.6, 1.39, 2.09, 0.36, 2.38, 1.63, 1, 0.76, 0.53, 2, 2.21, 0.61),
  y = c(3.52, 4.94, 3.83, 4.83, 3.05, 4.15, 5.13, 4.02, 4.23, 3.12, 5.16, 2.9, 5, 4.03, 2.39, 2.57, 3.86, 2.85),
  g = strsplit("cbcbcbccbbcbcabbba", "")[[1]]), 2.46e6, y ~ x*g*w)
