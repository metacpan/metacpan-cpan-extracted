# Alien::SentencePiece

Find or build Google SentencePiece C++ library for Perl.

## Usage

```perl
use Alien::SentencePiece;

my $cflags = Alien::SentencePiece->cflags;
my $libs   = Alien::SentencePiece->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::SentencePiece';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
