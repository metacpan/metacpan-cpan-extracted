!ru:en
# NAME

Liveman::RC - создаёт и считывает конфигурационный файл `livemanrc.md`

# SYNOPSIS

```perl
use Liveman::RC;

Liveman::RC->new->update;
```

Файл livemanrc.md является:
```markdown
# OPTIONS

Test harness: `prove` or `yath` (`-p`/`--prove` and `-y`/`--yath`).

* [ ] harhess: yath

Extra command line options for the harness (`-O`/`--options`).

* [ ] harness-options

Adds version to `requires` by outputting `-D`/`--cpanfile` and `-d`/`--diff-cpanfile`.

* [ ] with-version

Generate tests without `String::Diff`/`Data::Dumper`/`Term::ANSIColor` helpers. Assertions use plain `Test::More` (`is`, `like`, `ok`) without diff diagnostics.

* [ ] without-diff
```

# DESCRIPTION

Модуль отвечает за `livemanrc.md` – файл с опциями по умолчанию для `liveman`.

Файл содержит секцию `# OPTIONS`, в которой каждая опция записана пунктом списка с чекбоксом:

* `[X]` – опция применяется;
* `[ ]` – опция не применяется;
* `[X] option: value` – опция применяется со значением `value` (для нелогических опций).

Опции командной строки (`-w`/`-W`, `-v`/`-V`) переопределяют значения из файла.

# SUBROUTINES

## new (%param)

Конструктор. Инициализирует известные опции (`option`) и их описания (`remark`):

```perl
my $rc = Liveman::RC->new;

$rc->{option}{'with-version'}      # -> 0
$rc->{option}{'without-diff'}      # -> 0
$rc->{option}{'harhess'}           # => yath
$rc->{option}{'harness-options'}   # -> ""
```

Можно создавать с другим путём к файлу:

```perl
Liveman::RC->new(livemanrc => "sub/custom.md")->livemanrc  # => sub/custom.md
```

## livemanrc ()

Возвращает путь к конфигурационному файлу (по умолчанию `livemanrc.md`):

```perl
Liveman::RC->new->livemanrc  # -> "livemanrc.md"
```

## load ()

Считывает `livemanrc.md` (если он есть) и заполняет `option` значениями из секции `# OPTIONS`. Если файла нет – ничего не меняет.

```perl
use File::Slurper qw/read_text write_text/;

write_text 'livemanrc.md', << 'END';
# OPTIONS

* [X] with-version

* [ ] without-diff
END

my $rc = Liveman::RC->new->load;
$rc->{option}{'with-version'}   # -> 1
$rc->{option}{'without-diff'}   # -> 0
```

Отсутствующие в файле опции сохраняют значения по умолчанию. Неизвестная опция вызывает предупреждение.

## update ()

Создаёт `livemanrc.md`, если его нет, или дописывает в секцию `# OPTIONS` недостающие опции, не трогая уже описанные.

Создание с нуля – файл содержит все известные опции:

```perl
unlink 'livemanrc.md';
Liveman::RC->new->update;

my $rc_content = read_text 'livemanrc.md';

$rc_content =~ /\* \[ \] with-version/  # -> 1
$rc_content =~ /\* \[ \] without-diff/  # -> 1
```

Дописывание недостающей опции в существующую секцию:

```perl
write_text 'livemanrc.md', << "END";
# OPTIONS

My custom description.

* [X] with-version
END

Liveman::RC->new->load->update;

my $upd = read_text 'livemanrc.md';

$upd =~ /My custom description/ # -> 1
$upd =~ /\* \[X\] with-version/ # -> 1
$upd =~ /\* \[ \] without-diff/ # -> 1
```

Повторный вызов `update` идемпотентен:

```perl
my $before = read_text 'livemanrc.md';

Liveman::RC->new->load->update;

my $after = read_text 'livemanrc.md';

$before eq $after  # -> 1
```

# AUTHOR

Yaroslav O. Kosmina <dart@cpan.org>

# LICENSE

⚖ **GPLv3**

# COPYRIGHT

The Liveman::RC module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.
