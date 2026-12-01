# Alien::FAISS

Find or build Meta FAISS vector search library for Perl.

## Usage

```perl
use Alien::FAISS;

my $cflags = Alien::FAISS->cflags;
my $libs   = Alien::FAISS->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::FAISS';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
