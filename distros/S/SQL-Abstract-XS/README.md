# SQL::Abstract::XS

Very fast SQL generation for Perl. It generates what [SQL::Abstract::Pg](https://metacpan.org/pod/SQL::Abstract::Pg)
generates, the module behind [Mojo::Pg](https://metacpan.org/pod/Mojo::Pg) and
[Mojo::SQLite](https://metacpan.org/pod/Mojo::SQLite), about 250 times faster.

```perl
use SQL::Abstract::XS;

my $sql = SQL::Abstract::XS->new;

# "SELECT id, name FROM users WHERE ( active = ? AND role IN ( ?, ? ) )  ORDER BY name DESC LIMIT ?"
my ($stmt, @bind) = $sql->select('users', ['id', 'name'], {active => 1, role => {-in => ['admin', 'editor']}},
  {order_by => {-desc => 'name'}, limit => 10});
```

With Mojo::Pg:

```perl
my $pg = Mojo::Pg->new('postgresql://postgres@/test');
$pg->abstract(SQL::Abstract::XS->new(array_datatypes => 1, name_sep => '.', quote_char => '"'));
```

And with Mojo::SQLite, where the dialect takes care of what SQLite writes differently:

```perl
my $sqlite = Mojo::SQLite->new('sqlite:test.db');
$sqlite->abstract(SQL::Abstract::XS->new(dialect => 'SQLite', name_sep => '.', quote_char => '"'));
```

## How fast

Microseconds, with Perl 5.42 and PostgreSQL 19 on an Apple M4 Max.

|                      | SQL::Abstract::Pg | SQL::Abstract::XS | SQL written by hand |
|----------------------|------------------:|------------------:|--------------------:|
| Generate a statement |              91.4 |              0.36 |                     |
| SELECT with Mojo::Pg |              95.1 |              36.0 |                35.8 |
| UPDATE with Mojo::Pg |             131.6 |              37.7 |                36.1 |

The first line is the average of eight typical statements, the other two are whole queries for one row to a local
database. Most of what a simple query costs with Mojo::Pg today is generating its SQL.

## What it is not

There is only SQL generation: no custom operators, no plugins, nothing to override. Input that makes no sense is an
error and not a guess. And no input can make it crash or run code, see "SECURITY" in the
[documentation](lib/SQL/Abstract/XS.pm).

## Installation

Nothing but Perl 5.16 or newer and a C compiler.

```sh
cpanm SQL::Abstract::XS
```

## Documentation

The [module documentation](lib/SQL/Abstract/XS.pm) is the reference, the
[tutorial](lib/SQL/Abstract/XS/Tutorial.pod) shows everything that can be generated. Maintainers should read
[docs/Design.md](docs/Design.md).

## Thanks

To Nathan Wiger, Matt S Trout and everyone else who made [SQL::Abstract](https://metacpan.org/pod/SQL::Abstract). The
idea, the notation and the behavior are all theirs, this module only generates the same statements faster. It was
written by following their code, and it is tested against their module and their test suite.

## License

Copyright (C) 2026, Sebastian Riedel.

This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself.
