!ru:en
# NAME

Liveman::CoverBadge - создаёт SVG-бэйдж покрытия из отчёта html и сохраняет его в файл

# SYNOPSIS

```perl
use Liveman::CoverBadge;

my $cover_badge = Liveman::CoverBadge->new;

$cover_badge->{coverage_html}  # => cover_db/coverage.html
$cover_badge->{badge_path}     # => doc/badges/total.svg
```

# DESCRIPTION

Модуль читает процент покрытия из html-отчёта `Devel::Cover` (`cover_db/coverage.html`), рисует SVG-бэйдж `coverage XX%` с цветом по порогу и сохраняет его в `doc/badges/total.svg`.

Цвет зависит от покрытия:

* `>= 90` – `#00FA9A` (зелёный);
* `>= 80` – `#ADFF2F` (жёлто-зелёный);
* `>= 70` – `#FFFF00` (жёлтый);
* иначе – `#DC143C` (красный).

Модуль используется автоматически в `Liveman::tests` после прогона тестов с покрытием.

# SUBROUTINES

## new (%param)

Конструктор. Задаёт пути по умолчанию и шаблон SVG:

* `coverage_html` – путь к html-отчёту (по умолчанию `cover_db/coverage.html`);
* `badge_path` – путь к файлу бэйджа (по умолчанию `doc/badges/total.svg`);
* `template` – SVG-шаблон с плейсхолдерами `$LEFT`, `$RIGHT`, `$COLOR`, `$FILL`.

```perl
my $cover_badge = Liveman::CoverBadge->new;

$cover_badge->{coverage_html}  # => cover_db/coverage.html
$cover_badge->{badge_path}     # => doc/badges/total.svg
```

Можно переопределить пути:

```perl
my $cover_badge = Liveman::CoverBadge->new(badge_path => 'doc/cover.svg');

$cover_badge->{badge_path}  # => doc/cover.svg
```

## svg ($percentage)

Возвращает строку SVG-бэйджа для заданного процента покрытия. Цвет выбирается по порогу.

```perl
my $cover_badge = Liveman::CoverBadge->new;

my $svg = $cover_badge->svg(95);
$svg =~ /coverage/  # -> 1
$svg =~ /95%/       # -> 1
$svg =~ /#00FA9A/   # -> 1
```

Пороги цвета:

```perl
my $cover_badge = Liveman::CoverBadge->new;

$cover_badge->svg(90) =~ /#00FA9A/  # -> 1
$cover_badge->svg(89) =~ /#ADFF2F/  # -> 1
$cover_badge->svg(80) =~ /#ADFF2F/  # -> 1
$cover_badge->svg(79) =~ /#FFFF00/  # -> 1
$cover_badge->svg(70) =~ /#FFFF00/  # -> 1
$cover_badge->svg(69) =~ /#DC143C/  # -> 1
```

## load ()

Считывает html-отчёт покрытия и сохраняет процент в `coverage`.

File cover_db/coverage.html:
```html
<table><tfoot><tr><td>Total coverage</td><td class="pc">75.5</td></tr></tfoot></table>
```

```perl
my $cover_badge = Liveman::CoverBadge->new->load;

$cover_badge->{coverage}  # -> 75.5
```

Если отчёт не содержит данных покрытия, `coverage` остаётся неопределённым.

## save ()

Сохраняет бэйдж в `badge_path`, создавая при необходимости директории. SVG строится по уже загруженному `coverage`.

```perl
my $cover_badge = Liveman::CoverBadge->new->load->save;

-e 'doc/badges/total.svg'  # -> 1

my $badge = do { open my $f, '<', 'doc/badges/total.svg' or die $!; local $/; <$f> };
$badge =~ /coverage/  # -> 1
$badge =~ /75.5%/     # -> 1
```

# AUTHOR

Yaroslav O. Kosmina <dart@cpan.org>

# LICENSE

⚖ **GPLv3**

# COPYRIGHT

The Liveman::CoverBadge module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.
