# Alien::DuckDB

Find or build the DuckDB C library for Perl.

## Usage

```perl
use Alien::DuckDB;

my $cflags = Alien::DuckDB->cflags;
my $libs   = Alien::DuckDB->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::DuckDB';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
