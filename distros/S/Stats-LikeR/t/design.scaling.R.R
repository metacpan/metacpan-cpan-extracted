# Generator for the frozen values in t/design.scaling.R.t.
#
# Re-run from the distribution's root (about 2 s) with
#
#     Rscript t/design.scaling.R.R > /tmp/scaling.pl
#
# and paste the output over the block between the two "generated" lines of the
# .t file.  The test itself never runs this script, or R.  Produced with R
# 4.6.2, survey 4.5, ivreg 0.6-8, sandwich 3.1-3, countreg 0.3-0, survival
# 3.8-13, lme4 2.0-6 and lmerTest 3.2-1, on the data files that the generators
# of t/svyglm.R.t, t/ivreg.R.t, t/zerotrunc_hurdle.R.t, t/coxph_extended.R.t,
# t/lmer.R.t and t/glmer.poisson.R.t wrote from those packages.
#
# The fits are made in R on the data as they are.  The test multiplies columns
# by powers of two, which is exact, and expects these values times the inverse
# power: R's own fits cannot be asked for at those scales (lmer(), of a slope on
# Days * 2^60: "Downdated VtV is not positive definite").
suppressMessages({library(survey); library(ivreg); library(sandwich); library(countreg)
                  library(survival); library(lme4); library(lmerTest); library(numDeriv)})
options(digits = 17)
num <- function(v) paste0("[", paste(sprintf("%.17g", unname(v)), collapse = ", "), "]")
str <- function(v) paste0("[", paste0("'", v, "'", collapse = ", "), "]")
name <- function(n) sub("^\\(Intercept\\)$", "Intercept", n)
out <- function(key, l) {
  cat(sprintf("$E{%s} = {\n", key))
  for (k in names(l)) cat(sprintf("\t%s => %s,\n", k, if (is.character(l[[k]])) str(l[[k]]) else if (length(l[[k]]) == 1) sprintf("%.17g", l[[k]]) else num(l[[k]])))
  cat("};\n")
}
table <- function(m, V = vcov(m)) list(names = name(names(coef(m))), coef = coef(m), se = sqrt(diag(as.matrix(V))))

## ?svyglm: the stratified design, both models, with the glm.control() epsilon
## that svyglm() here has too
S <- read.csv("t/apistrat.csv")
ds <- svydesign(id = ~1, strata = ~stype, weights = ~pw, data = S, fpc = ~fpc)
out("svy_g", table(svyglm(api00 ~ ell + meals + mobility, design = ds)))
out("svy_b", table(svyglm(sch.wide ~ ell + meals + mobility, design = ds, family = quasibinomial())))

## ?Kmenta: the demand equation
K <- read.csv("t/Kmenta.csv")
m <- ivreg(Q ~ P + D | D + F + A, data = K)
for (hc in c("model", "HC1")) {
  s <- if (hc == "model") summary(m, diagnostics = TRUE) else summary(m, vcov. = function(x) sandwich::vcovHC(x, type = "HC1"), diagnostics = TRUE)
  out(paste0("iv_", hc), list(names = name(names(coef(m))), coef = coef(m), se = s$coefficients[, 2],
    wald = s$waldtest[1], weak = s$diagnostics[1, "statistic"], wu = s$diagnostics[2, "statistic"],
    sargan = s$diagnostics[3, "statistic"], rsq = s$r.squared))
}

## countreg inst/tinytest: the crab satellites.  zerotrunc()'s BFGS answer is
## polished by Newton steps on the zero-truncated Poisson log-likelihood, and the
## standard errors are from numDeriv's Hessian of it.
C <- read.csv("t/CrabSatellites.csv")
polish <- function(th, f) {
  for (i in 1:6) th <- th - solve(numDeriv::hessian(f, th), numDeriv::grad(f, th))
  list(coef = th, se = sqrt(diag(solve(-numDeriv::hessian(f, th)))), ll = f(th))
}
Xc <- cbind(1, C$width, C$colorn); y <- C$satellites; p <- y > 0
ztp <- function(b) { mu <- exp(drop(Xc[p, ] %*% b)); sum(dpois(y[p], mu, log = TRUE) - log(-expm1(-mu))) }
z <- zerotrunc(satellites ~ width + colorn, data = C, subset = satellites > 0)
z <- polish(coef(z), ztp)
out("zt", list(names = c("Intercept", "width", "colorn"), coef = z$coef, se = z$se, ll = z$ll))
h <- glm(I(satellites > 0) ~ width + colorn, binomial, C, control = glm.control(epsilon = 1e-15))
out("hu_zero", list(names = c("Intercept", "width", "colorn"), coef = coef(h), se = sqrt(diag(vcov(h))), ll = as.numeric(logLik(h))))

## survival's tests/bladder.R: the gap-stratified models of bladder2
B <- read.csv("t/bladder2.csv")
for (ro in c(FALSE, TRUE)) {
  f <- if (ro) Surv(start, stop, event) ~ rx + size + number + strata(enum) + cluster(id) else Surv(start, stop, event) ~ rx + size + number + strata(enum)
  m <- coxph(f, B, eps = 1e-14, iter.max = 50)
  out(paste0("cox_", if (ro) "robust" else "model"),
      c(table(m), list(wald = m$wald.test, score = m$score, ll = m$loglik[2]), if (ro) list(rscore = m$rscore),
        ## Breslow's ties, for which equal case weights only multiply the likelihood
        local({ b <- coxph(f, B, ties = "breslow", eps = 1e-14, iter.max = 50)
          c(list(wald_breslow = b$wald.test), if (ro) list(rscore_breslow = b$rscore)) })))
}

## ?sleepstudy, and ?lmer's uncorrelated model, taken to the optimum as in
## t/lmer.R.R
L <- read.csv("t/sleepstudy.csv")
opt <- function(par, fn, lower, upper, control) {
  o <- nlminb(par, fn, lower = lower, upper = upper, control = list(eval.max = 1e5, iter.max = 1e5, rel.tol = 1e-15, x.tol = 1e-15, step.min = 1e-12))
  o2 <- optim(o$par, fn, method = "Nelder-Mead", control = list(reltol = 1e-16, maxit = 1e5))
  if (o2$value < o$objective && all(o2$par >= lower)) o <- list(par = o2$par, objective = o2$value)
  list(par = o$par, fval = o$objective, conv = 0, message = "")
}
for (k in c("reml", "ml", "uncorr")) {
  f <- if (k == "uncorr") Reaction ~ Days + (1 | Subject) + (0 + Days | Subject) else Reaction ~ Days + (Days | Subject)
  ctl <- lmerControl(optimizer = opt, calc.derivs = FALSE)
  m <- lmerTest::lmer(f, L, REML = k != "ml", control = ctl)
  ct <- coef(summary(m)); v <- as.data.frame(VarCorr(m))
  crit <- function(m) if (k == "ml") as.numeric(-2 * logLik(m)) else REMLcrit(m)
  L$Days8 <- L$Days * 8 # what a power of two does to the criterion, from lme4 itself
  m8 <- lmerTest::lmer(as.formula(gsub("Days", "Days8", deparse1(f))), L, REML = k != "ml", control = ctl)
  out(paste0("lmer_", k), list(names = name(rownames(ct)), coef = ct[, 1], se = ct[, 2], df = ct[, 3], theta = getME(m, "theta"),
      sd = v$sdcor[is.na(v$var2) & v$grp != "Residual"], sigma = sigma(m), crit = crit(m), crit8 = crit(m8)))
}

## lme4's man/glmer.Rd-style Poisson fit of MASS's epil with a random slope of
## Visit; exactify() is explained in t/glmer.R.R
P <- read.csv("t/glmer.epil.csv")
exactify <- function(fn) {
  r <- environment(fn); nt <- length(r$pp$theta)
  function(p) { d <- fn(p); if (!is.finite(d)) return(d)
    .Call(lme4:::glmerLaplace, r$pp$ptr(), r$resp$ptr(), as.integer(length(p) > nt), 1e-13, 100L, 0L) }
}
gopt <- function(par, fn, lower, upper, control, ...) {
  fn <- exactify(fn); o <- list(par = par, fval = fn(par))
  for (i in 1:20) {
    f0 <- o$fval; r <- opt(o$par, fn, lower, upper); if (r$fval < f0) o <- r
    if (f0 - o$fval <= 1e-13 * abs(f0)) break
  }
  list(par = o$par, fval = o$fval, conv = 0, message = "")
}
m <- glmer(y ~ Base + Visit + (0 + Visit | subject), P, poisson,
           control = glmerControl(optimizer = c("gopt", "gopt"), tolPwrss = 1e-13, calc.derivs = FALSE))
x <- c(getME(m, "theta"), fixef(m)); fe <- exactify(update(m, devFunOnly = TRUE))
V <- 2 * solve(numDeriv::hessian(fe, x))[-1, -1]
out("glmer", list(names = name(names(fixef(m))), coef = fixef(m), se = sqrt(diag(V)), theta = abs(x[[1]]), ll = -fe(x) / 2))
