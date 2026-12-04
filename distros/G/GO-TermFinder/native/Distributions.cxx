/***********************************************************************
 *
 * File        : Distributions.cxx
 * Author      : Ihab A.B. Awad
 * Date Begun  : October 08 2004
 *
 *
 * License information (the MIT license)
 *
 * Copyright (c) 2004 Ihab A.B. Awad; Stanford University

 * Permission is hereby granted, free of charge, to any person
 * obtaining a copy of this software and associated documentation
 * files (the "Software"), to deal in the Software without
 * restriction, including without limitation the rights to use, copy,
 * modify, merge, publish, distribute, sublicense, and/or sell copies
 * of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be
 * included in all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
 * EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
 * MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
 * NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
 * HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
 * WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 * DEALINGS IN THE SOFTWARE.
 *
 **********************************************************************/

#include "Distributions.hxx"

#include <algorithm>
#include <cstddef>
#include <math.h>
#include <stdexcept>

Distributions::Distributions(const int maxPopulationSize)
  : _maxPopulationSize(maxPopulationSize)
{
  if (maxPopulationSize < 0) {
    throw std::out_of_range("Maximum population size must be nonnegative");
  }
  buildLogFactorialCache();
}

Distributions::~Distributions()
{
}

void
Distributions::validateHypergeometric(const int x, const int n,
                                     const int M, const int N) const
{
  if (N < 0 || N > this->_maxPopulationSize) {
    throw std::out_of_range("Population size is outside the factorial cache");
  }
  if (n < 0 || n > N || M < 0 || M > N || x < 0) {
    throw std::invalid_argument("Hypergeometric arguments require 0 <= n, M <= N and x >= 0");
  }
}

double
Distributions::pValueByHypergeometric(const int x, 
				      const int n, 
				      const int M, 
				      const int N)
{
  validateHypergeometric(x, n, M, N);
  const int lower = std::max(0, n - (N - M));
  const int upper = std::min(n, M);
  if (x <= lower) {
    return 1;
  }
  if (x > upper) {
    return 0;
  }

  double pValue = 0;
  for (int i = x; i < upper; i++) {
    pValue += this->hypergeometric(i, n, M, N);
  }
  pValue += this->hypergeometric(upper, n, M, N);

  if (pValue > 1){ /* fix rounding errors */

    pValue = 1;
  }

  return pValue;

}

double
Distributions::hypergeometric(const int x,
			      const int n,
			      const int M,
			      const int N)
{
  validateHypergeometric(x, n, M, N);
  if (x < std::max(0, n - (N - M)) || x > std::min(n, M)) {
    return 0;
  }

  double z =
    this->logNCr(M, x) +
    this->logNCr(N - M, n - x)  -
    this->logNCr(N, n);
  return exp(z);
}

double
Distributions::logNCr(const int n,
		      const int r)
{
  if (n < 0 || n > this->_maxPopulationSize || r < 0 || r > n) {
    throw std::out_of_range("logNCr requires 0 <= r <= n within the factorial cache");
  }

  const std::pair< int, int > key(n, r);
  LogNCrMap::const_iterator found = this->_logNCrCache.find(key);

  if (found != this->_logNCrCache.end()) {

    return found->second;

  } else {

    double value = computeLogNCr(n, r);
    std::pair< std::pair< int, int >, double > entry(key, value);
    this->_logNCrCache.insert(entry);
    return value;
  }
}

double
Distributions::computeLogNCr(const int n,
			     const int r)
{
  return
    this->logFactorial(n) - 
    (this->logFactorial(r) + this->logFactorial(n - r));
}

void
Distributions::buildLogFactorialCache()
{
  this->_logFactorialCache.resize(static_cast<std::size_t>(this->_maxPopulationSize) + 1);

  this->_logFactorialCache[0] = 0;

  for (std::size_t i = 1; i < this->_logFactorialCache.size(); i++) {
    this->_logFactorialCache[i] =
      this->_logFactorialCache[i - 1] + log(i);
  }
}

double
Distributions::logFactorial(const int n)
{
  if (n < 0 || n > this->_maxPopulationSize) {
    throw std::out_of_range("Factorial argument is outside the cache");
  }
  return this->_logFactorialCache[n];
}
