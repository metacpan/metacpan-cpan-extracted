# Alien::Arrow

Find or build Apache Arrow and Parquet C++ libraries for Perl.

## Usage

```perl
use Alien::Arrow;

my $cflags = Alien::Arrow->cflags;
my $libs   = Alien::Arrow->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::Arrow';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
