<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="logo/perlier-wordmark-dark.svg">
    <img src="logo/perlier-wordmark-light.svg" alt="perlier" height="96">
  </picture>
</h1>

[![CI](https://github.com/pmb0/perlier/actions/workflows/ci.yml/badge.svg)](https://github.com/pmb0/perlier/actions/workflows/ci.yml)
[![CPAN](https://img.shields.io/cpan/v/Perlier?label=CPAN)](https://metacpan.org/dist/Perlier)
[![Perl](https://img.shields.io/badge/perl-5.26%2B-39457E)](#install)
[![License](https://img.shields.io/cpan/l/Perlier)](LICENSE)

An opinionated code formatter for Perl, in the spirit of
[Prettier](https://prettier.io). However the code was laid out before, the
result is the same: nothing to discuss in code review, no `.perltidyrc` to
agree on.

perlier never changes what your code does. It writes a file only after
checking that perl compiles the result to the same program.

## Install

Linux or macOS, perl 5.26+, a C compiler:

```sh
cpanm Perlier
```

## Use

```sh
perlier --write lib t        # format files and directories in place
perlier --check lib t        # list unformatted files, exit 1 if any
perlier lib/My/App.pm        # print the formatted file
```

To check the result, perlier compiles your code like `perl -c` does, with
`lib` and `t/lib` on the path; `-I dir` adds more. Strings, regexes,
heredocs and POD are never touched.

As with Prettier, `# perlier-ignore` keeps the next statement as written,
and files listed in `.perlierignore` or `.gitignore` are skipped:

```gitignore
# the line numbers in these files matter
t/fixtures/
/t/stacktrace.t
```

## Options

perlier reads Prettier's options from `.prettierrc`, and from `.perlierrc`
for settings that apply to Perl only:

```yaml
printWidth: 80        # line width
tabWidth: 2           # spaces per indentation level
useTabs: false        # indent with tabs
trailingComma: all    # all or none
bracketSpacing: true  # { a => 1 } or {a => 1}
endOfLine: lf         # lf, crlf or auto
```

These are the defaults. Prettier's `overrides` work too; options for other
languages are ignored.

## Compared with perltidy

perltidy with its default settings, then perlier.

<!-- comparison:start -->
### A callback stays on the call's line

perltidy:

```perl
$app->hook(
    before_dispatch => sub ($c) {
        my $user = $c->current_user;
        $c->stash( user => $user );
        $c->app->log->debug( "user " . $user->id );
    }
);
```

perlier:

```perl
$app->hook(before_dispatch => sub ($c) {
  my $user = $c->current_user;
  $c->stash(user => $user);
  $c->app->log->debug("user " . $user->id);
});
```

### No column alignment: a new key does not touch the other lines

perltidy:

```perl
my %config = (
    host            => 'localhost',
    port            => 5432,
    max_connections => 20,
    timeout         => $ENV{DB_TIMEOUT} // 30,
);
my $user   = $users->find($id)                      // return;
my $orders = $user->orders->search( { open => 1 } ) // [];
```

perlier:

```perl
my %config = (
  host => 'localhost',
  port => 5432,
  max_connections => 20,
  timeout => $ENV{DB_TIMEOUT} // 30,
);
my $user = $users->find($id) // return;
my $orders = $user->orders->search({ open => 1 }) // [];
```

### Nested calls break from the outside in, with trailing commas

perltidy:

```perl
my $mail = Email::Simple->create(
    header => [
        To      => $user->email,
        From    => 'shop@example.com',
        Subject => "Order $order_id"
    ],
    body => $text
);
```

perlier:

```perl
my $mail = Email::Simple->create(
  header => [
    To => $user->email,
    From => 'shop@example.com',
    Subject => "Order $order_id",
  ],
  body => $text,
);
```

### Chained ternaries

perltidy:

```perl
my $label =
    $stock == 0 ? 'sold out'
  : $stock < 5  ? 'only a few left'
  : $stock < 50 ? 'in stock'
  :               'plenty';
```

perlier:

```perl
my $label =
  $stock == 0
    ? 'sold out'
    : $stock < 5
      ? 'only a few left'
      : $stock < 50
        ? 'in stock'
        : 'plenty';
```

### Blocks are always broken, long conditions break inside the parentheses

perltidy:

```perl
if    ( $order->is_paid ) { $order->ship }
elsif ($order->is_pending
    && $order->created_at < $yesterday
    && !$order->customer->is_vip )
{
    $order->cancel;
}
else { return }
```

perlier:

```perl
if ($order->is_paid) {
  $order->ship;
} elsif (
  $order->is_pending &&
  $order->created_at < $yesterday &&
  !$order->customer->is_vip
) {
  $order->cancel;
} else {
  return;
}
```

### Named subs are always broken, short anonymous ones may stay on one line

perltidy:

```perl
sub name ($self) { return $self->{name} }
my @adults = grep { $_->age >= 18 } @people;
```

perlier:

```perl
sub name ($self) {
  return $self->{name};
}
my @adults = grep { $_->age >= 18 } @people;
```

### Long boolean and // chains break after each operator

perltidy:

```perl
return 1
  if $user->is_admin
  || $post->author_id == $user->id && !$post->is_locked
  || $user->has_role('moderator');
```

perlier:

```perl
return 1
  if $user->is_admin ||
    $post->author_id == $user->id && !$post->is_locked ||
    $user->has_role('moderator');
```

### Comments and blank lines stay where they are

perltidy:

```perl
my @plugins = (
    'Auth',    # must come first
    'Session',

    # optional
    'Cache', 'Metrics',
);
```

perlier:

```perl
my @plugins = (
  'Auth', # must come first
  'Session',

  # optional
  'Cache',
  'Metrics',
);
```

### map / grep / sort pipelines get one stage per line

perltidy:

```perl
my @names =
  map  { $_->name }
  sort { $a->last_login <=> $b->last_login }
  grep { $_->is_active && !$_->is_bot } $team->members;
```

perlier:

```perl
my @names = map { $_->name }
  sort { $a->last_login <=> $b->last_login }
  grep { $_->is_active && !$_->is_bot }
  $team->members;
```

<!-- comparison:end -->

## Adopting perlier

Format everything in one commit and keep it out of `git blame`:

```sh
perlier --write lib t script
git commit -am 'Format with perlier'
git rev-parse HEAD >> .git-blame-ignore-revs
git config blame.ignoreRevsFile .git-blame-ignore-revs
```

Commit `.git-blame-ignore-revs` too; GitHub honours it without the config.

With [pre-commit](https://pre-commit.com), in `.pre-commit-config.yaml`:

```yaml
repos:
  - repo: https://github.com/pmb0/perlier
    rev: 1.0.1
    hooks:
      - id: perlier
```

## From Perl

```perl
use Perlier;

my $result = Perlier->for_file($path)->format_source($bytes, $path);
print $result->output if !$result->is_refused;
```

See [Perlier](https://metacpan.org/pod/Perlier) for the details.

## License

Same terms as Perl 5. Includes
[tree-sitter](https://github.com/tree-sitter/tree-sitter) and the generated
sources of [tree-sitter-perl](https://github.com/tree-sitter-perl/tree-sitter-perl)
(both MIT).
