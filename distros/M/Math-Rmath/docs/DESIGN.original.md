# Module name

Math::Rmath

# Goals

- A production-grade Perl module, Math::Rmath, exposing Rmath's distributions, special functions and numeric utilities. Perl 5.36 or later.
- The C source is vendored from https://github.com/wch/r-source at a pinned release tag. The user needs only a C compiler (gcc) in PATH.
- R-level function and argument names are the public API (lower.tail becomes lower_tail, log.p becomes log_p).
- Zero-copy vectorization: data crosses the Perl/C boundary once per call, as a pointer to a contiguous double buffer.
- MathVector, an owned contiguous numeric buffer, is the shared numeric type for this module and for future matrix and dataframe libraries.
- Idiomatic Perl: method chaining, safe overloads, coderef callbacks.
- R's default RNG (Mersenne-Twister) and set.seed scrambling are ported, so seeded streams match R.
- Also implement L'Ecuyer-CMRG random number generator for R. Use the C source for it from R source.

# Implementation 

Design an intuitive API for this module using Perl features. 

Nonnegotiables:
	•	avoid data copying Perl to C and vice versa 
	•	Performance with efficiency 
	•	Modular scalable architecture 

- The user might want to generate any number of random numbers in perl.
- The functions should have same named parameters as in R with dot in parameter names replaced with underscores.

- Create a NA and NaN aware low level vector data structure with double as datatype. 
The functions should work with scalar and vector as input. Output should be vector whatever the input. Output for scalar can be single element vector. It should support slicing and indexing.

- Use concept of validity bitmap to handle NA and NaN. Handle the missing data, NaN correctly. And propagate them accurately. 

- Method chaining should work, for example rnorm(100000)->dnorm() -> pnorm() should work without copying.

# Random number generator

- Use Mersenne twister as default with other generators in Rmath library. The generated numbers should be identical as R.

# Methods
Implement following methods in the low level vector: sum, length, mean, median, quantiles, IQR, select to filter the values, convert to perl array. Use high performance efficient algorithms. Combining vectors should work.


# Examples that should work

See EXAMPLES.pl


# Future integration

- Make the low level datatype to be used with pdl arrays.
