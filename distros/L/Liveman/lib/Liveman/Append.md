!ru:en
# NAME

Liveman::Append - добавляет секции для методов и функций из `lib/**.pm` в `lib/**.md`

# SYNOPSIS

```perl
use Liveman::Append;

my $liveman_append = Liveman::Append->new;

ref $liveman_append     # => Liveman::Append
```

# DESCRIPTION

Добавляет руководство по методам и функциям модулей (`lib/**.pm`) к их руководствам (`lib/**.md`).

1. Методы – это Perl-подпрограмма, начинающаяся с ключевого слова `sub`.
1. Особенности – это свойства экземпляров добавляемые ООП-фреймворками, такими как `Aion`, `Mouse`, `Moose`, `Moo`, `Mo`, и начинающиеся с ключевого слова `has`.
1. Аспекты, хэвы и хэвлоки (`Aion`) – объявляются словами `aspect`, `have` и `havelock` с начала строки; попадают в секции `ASPECTS`, `HAVES` и `HAVELOCKS` соответственно.
1. `subtype` (`Aion::Types`) – объявляется словом `subtype` с любым отступом в начале строки и попадает в секцию `SUBTYPES`.

Новый мануал создаётся с секциями в порядке `FEATURES`, `SUBROUTINES`, `ASPECTS`, `HAVES`, `HAVELOCKS`, `SUBTYPES`. Если мануал уже есть, порядок его секций сохраняется – автор волен расположить их по своему усмотрению; недостающие секции лишь дописываются.

# SUBROUTINES

## new (@params)

Конструктор.

## mkmd ($md)

Создаёт md-файл.

## appends ()

Добавляет в `lib/**.md` из `lib/**.pm` подпрограммы и особенности.

## append ($path)

Добавляет подпрограммы и функции из модуля (`$path`) в его мануал.

File lib/Alt/The/Plan.pm:
```perl
package Alt::The::Plan;

# The table
have table => (name => 'alt_the_plan');

# Append has
has realloc => (is => 'ro');

sub planner {
	my ($self) = @_;
}

# This is first!
sub miting {
	my ($self, $meet, $man, $woman) = @_;
}

sub _exquise_me {
	my ($self, $meet, $man, $woman) = @_;
}

BEGIN {
	# The subtype Load
	subtype 'Load[the...]', where { ... };
}

# The aspect: has x => (alloc => 1);
aspect alloc => sub { ... };

# The havelock: have table => (name => '...');
havelock table => sub { ... };

1;
```

```perl
-e "lib/Alt/The/Plan.md" # -> undef

# Set the mocks:
*Liveman::Append::_git_user_name = sub {'Yaroslav O. Kosmina'};
*Liveman::Append::_git_user_email = sub {'dart@cpan.org'};
*Liveman::Append::_year = sub {2023};
*Liveman::Append::_license = sub {"Perl5"};
*Liveman::Append::_land = sub {"Rusland"};

my $liveman_append = Liveman::Append->new->append("lib/Alt/The/Plan.pm");
$liveman_append->{count}	# -> 1
$liveman_append->{added}	# -> 7

-e "lib/Alt/The/Plan.md" # -> 1

# And again:
$liveman_append = Liveman::Append->new->append("lib/Alt/The/Plan.pm");
$liveman_append->{count}	# -> 1
$liveman_append->{added}	# -> 0
```

File lib/Alt/The/Plan.md is:
```markdown
# NAME

Alt::The::Plan - 

# SYNOPSIS

\```perl
use Alt::The::Plan;

my $plan = Alt::The::Plan->new;
\```

# DESCRIPTION

.

# FEATURES

## realloc

Append has.

# SUBROUTINES

## planner ()

.

\```perl
my $plan = Alt::The::Plan->new;
$plan->planner  # -> .3
\```

## miting ($meet, $man, $woman)

This is first!

\```perl
my $plan = Alt::The::Plan->new;
$plan->miting($meet, $man, $woman)  # -> .3
\```

# ASPECTS

## alloc

The aspect: has x => (alloc => 1);.

# HAVES

## table

The table.

# HAVELOCKS

## table

The havelock: have table => (name => '...');.

# SUBTYPES

## Load[the...]

The subtype Load.

# AUTHOR

Yaroslav O. Kosmina <dart@cpan.org>

# LICENSE

⚖ **Perl5**

# COPYRIGHT

The Alt::The::Plan module is copyright © 2023 Yaroslav O. Kosmina. Rusland. All rights reserved.
```

`aspect`, `have` и `havelock` учитываются, только если стоят в начале строки (без ведущих пробелов); имена могут быть в кавычках. `subtype` учитывается с любым отступом в начале строки и попадает в секцию `SUBTYPES`.

File lib/Alt/The/Aspect.pm:
```perl
package Alt::The::Aspect;

aspect 'alloc' => sub { ... };

have table => (name => 'aspect');

havelock "table" => sub { ... };

BEGIN {
	subtype 'Load[the...]', where { ... };
}

# Not at the start of a line:
my $x = aspect skipped => sub { ... };
	have indented => (name => 'no');

1;
```

```perl
*Liveman::Append::_git_user_name = sub {'Yaroslav O. Kosmina'};
*Liveman::Append::_git_user_email = sub {'dart@cpan.org'};
*Liveman::Append::_year = sub {2023};
*Liveman::Append::_license = sub {"Perl5"};
*Liveman::Append::_land = sub {"Rusland"};

my $liveman_append = Liveman::Append->new->append("lib/Alt/The/Aspect.pm");
$liveman_append->{added}	# -> 4
```

File lib/Alt/The/Aspect.md is:
```markdown
# NAME

Alt::The::Aspect - 

# SYNOPSIS

\```perl
use Alt::The::Aspect;

my $aspect = Alt::The::Aspect->new;
\```

# DESCRIPTION

.

# FEATURES

# SUBROUTINES

# ASPECTS

## alloc

.

# HAVES

## table

.

# HAVELOCKS

## table

.

# SUBTYPES

## Load[the...]

.

# AUTHOR

Yaroslav O. Kosmina <dart@cpan.org>

# LICENSE

⚖ **Perl5**

# COPYRIGHT

The Alt::The::Aspect module is copyright © 2023 Yaroslav O. Kosmina. Rusland. All rights reserved.
```

# AUTHOR

Yaroslav O. Kosmina <dart@cpan.org>

# LICENSE

⚖ **GPLv3**

# COPYRIGHT

The Liveman::Append module is copyright © 2023 Yaroslav O. Kosmina. Rusland. All rights reserved.
