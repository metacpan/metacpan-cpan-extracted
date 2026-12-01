# Alien::MLPack

Find or build mlpack and Armadillo C++ libraries for Perl.

## Usage

```perl
use Alien::MLPack;

my $cflags = Alien::MLPack->cflags;
my $libs   = Alien::MLPack->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::MLPack';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
