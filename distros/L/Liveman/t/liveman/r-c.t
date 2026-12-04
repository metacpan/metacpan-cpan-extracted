use common::sense; use open qw/:std :utf8/;  use Carp qw//; use Cwd qw//; use File::Basename qw//; use File::Find qw//; use File::Slurper qw//; use File::Spec qw//; use File::Path qw//; use Scalar::Util qw//;  use Test::More 0.98;  BEGIN { 	$SIG{__DIE__} = sub { 		my ($msg) = @_; 		if(ref $msg) { 			$msg->{STACKTRACE} = Carp::longmess "?" if "HASH" eq Scalar::Util::reftype $msg; 			die $msg; 		} else { 			die Carp::longmess defined($msg)? $msg: "undef" 		} 	}; 	 	my $t = File::Slurper::read_text(__FILE__); 	 	my @dirs = File::Spec->splitdir(File::Basename::dirname(Cwd::abs_path(__FILE__))); 	my $project_dir = File::Spec->catfile(@dirs[0..$#dirs-2]); 	my $project_name = $dirs[$#dirs-2]; 	my @test_dirs = @dirs[$#dirs-2+2 .. $#dirs];  	my $live_root = File::Spec->catdir($ENV{LIVEMAN_TMPDIR} // File::Spec->tmpdir, '.liveman'); 	$ENV{TMPDIR} = $live_root;  	my $dir_for_tests = File::Spec->catfile($live_root, $project_name, join("!", @test_dirs, File::Basename::basename(__FILE__))); 	 	my $cwd = Cwd::abs_path(Cwd::getcwd); 	my $target = Cwd::abs_path($dir_for_tests) // ''; 	chdir File::Spec->rootdir if length $target && index($cwd, $target) == 0; 	if(-e $dir_for_tests) { 		File::Find::find(sub { chmod 0700, $_ if !/^\.{1,2}\z/ }, $dir_for_tests) if -d $dir_for_tests; 		File::Path::rmtree($dir_for_tests); 	} 	File::Path::mkpath($dir_for_tests); 	 	chdir $dir_for_tests or die "chdir $dir_for_tests: $!"; 	 	push @INC, "$project_dir/lib", "lib"; 	 	$ENV{PROJECT_DIR} = $project_dir; 	$ENV{DIR_FOR_TESTS} = $dir_for_tests; 	 	while($t =~ /^#\@> (.*)\n((#>> .*\n)*)#\@< EOF\n/gm) { 		my ($file, $code) = ($1, $2); 		$code =~ s/^#>> //mg; 		File::Path::mkpath(File::Basename::dirname($file)); 		File::Slurper::write_text($file, $code); 	} }   use String::Diff qw//; use Data::Dumper qw//; use Term::ANSIColor qw//;  { 	my $white = Term::ANSIColor::color('BRIGHT_WHITE'); 	my $red = Term::ANSIColor::color('BRIGHT_RED'); 	my $green = Term::ANSIColor::color('BRIGHT_GREEN'); 	my $reset = Term::ANSIColor::color('RESET'); 	my @diff = ( 		remove_open => "$white\[$red", 		remove_close => "$white]$reset", 		append_open => "$white\{$green", 		append_close => "$white}$reset", 	); 	 	sub _string_diff { 		my ($got, $expected, $chunk) = @_; 		$got = substr($got, 0, length $expected) if $chunk == 1; 		$got = substr($got, -length $expected) if $chunk == -1; 		String::Diff::diff_merge($got, $expected, @diff) 	} 	 	sub _struct_diff { 		my ($got, $expected) = @_; 		String::Diff::diff_merge( 			Data::Dumper->new([$got], ['diff'])->Indent(0)->Useqq(1)->Dump, 			Data::Dumper->new([$expected], ['diff'])->Indent(0)->Useqq(1)->Dump, 			@diff 		) 	} }  # 
# # NAME
# 
# Liveman::RC - создаёт и считывает конфигурационный файл `livemanrc.md`
# 
# # SYNOPSIS
# 
subtest 'SYNOPSIS' => sub { 
use Liveman::RC;

Liveman::RC->new->update;

# 
# Файл livemanrc.md является:
{ my $s = 'livemanrc.md'; open my $__f__, '<:encoding(UTF-8)', $s or die "Read $s: $!"; my $got = join '', <$__f__>; close $__f__; my $expected = '# OPTIONS

Test harness: `prove` or `yath` (`-p`/`--prove` and `-y`/`--yath`).

* [ ] harhess: yath

Extra command line options for the harness (`-O`/`--options`).

* [ ] harness-options

Adds version to `requires` by outputting `-D`/`--cpanfile` and `-d`/`--diff-cpanfile`.

* [ ] with-version

Generate tests without `String::Diff`/`Data::Dumper`/`Term::ANSIColor` helpers. Assertions use plain `Test::More` (`is`, `like`, `ok`) without diff diagnostics.

* [ ] without-diff
'; ::ok $got eq $expected, 'File livemanrc.md' or ::diag ::_string_diff($got, $expected) }
# 
# # DESCRIPTION
# 
# Модуль отвечает за `livemanrc.md` – файл с опциями по умолчанию для `liveman`.
# 
# Файл содержит секцию `# OPTIONS`, в которой каждая опция записана пунктом списка с чекбоксом:
# 
# * `[X]` – опция применяется;
# * `[ ]` – опция не применяется;
# * `[X] option: value` – опция применяется со значением `value` (для нелогических опций).
# 
# Опции командной строки (`-w`/`-W`, `-v`/`-V`) переопределяют значения из файла.
# 
# # SUBROUTINES
# 
# ## new (%param)
# 
# Конструктор. Инициализирует известные опции (`option`) и их описания (`remark`):
# 
::done_testing; }; subtest 'new (%param)' => sub { 
my $rc = Liveman::RC->new;

local ($::_g0 = do {$rc->{option}{'with-version'}}, $::_e0 = do {0}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc->{option}{\'with-version\'}      # -> 0' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$rc->{option}{'without-diff'}}, $::_e0 = do {0}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc->{option}{\'without-diff\'}      # -> 0' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$rc->{option}{'harhess'}}, $::_e0 = "yath"); ::ok $::_g0 eq $::_e0, '$rc->{option}{\'harhess\'}           # => yath' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$rc->{option}{'harness-options'}}, $::_e0 = do {""}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc->{option}{\'harness-options\'}   # -> ""' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Можно создавать с другим путём к файлу:
# 

local ($::_g0 = do {Liveman::RC->new(livemanrc => "sub/custom.md")->livemanrc}, $::_e0 = "sub/custom.md"); ::ok $::_g0 eq $::_e0, 'Liveman::RC->new(livemanrc => "sub/custom.md")->livemanrc  # => sub/custom.md' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# ## livemanrc ()
# 
# Возвращает путь к конфигурационному файлу (по умолчанию `livemanrc.md`):
# 
::done_testing; }; subtest 'livemanrc ()' => sub { 
local ($::_g0 = do {Liveman::RC->new->livemanrc}, $::_e0 = do {"livemanrc.md"}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, 'Liveman::RC->new->livemanrc  # -> "livemanrc.md"' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# ## load ()
# 
# Считывает `livemanrc.md` (если он есть) и заполняет `option` значениями из секции `# OPTIONS`. Если файла нет – ничего не меняет.
# 
::done_testing; }; subtest 'load ()' => sub { 
use File::Slurper qw/read_text write_text/;

write_text 'livemanrc.md', << 'END';
# OPTIONS

* [X] with-version

* [ ] without-diff
END

my $rc = Liveman::RC->new->load;
local ($::_g0 = do {$rc->{option}{'with-version'}}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc->{option}{\'with-version\'}   # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$rc->{option}{'without-diff'}}, $::_e0 = do {0}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc->{option}{\'without-diff\'}   # -> 0' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Отсутствующие в файле опции сохраняют значения по умолчанию. Неизвестная опция вызывает предупреждение.
# 
# ## update ()
# 
# Создаёт `livemanrc.md`, если его нет, или дописывает в секцию `# OPTIONS` недостающие опции, не трогая уже описанные.
# 
# Создание с нуля – файл содержит все известные опции:
# 
::done_testing; }; subtest 'update ()' => sub { 
unlink 'livemanrc.md';
Liveman::RC->new->update;

my $rc_content = read_text 'livemanrc.md';

local ($::_g0 = do {$rc_content =~ /\* \[ \] with-version/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc_content =~ /\* \[ \] with-version/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$rc_content =~ /\* \[ \] without-diff/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$rc_content =~ /\* \[ \] without-diff/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Дописывание недостающей опции в существующую секцию:
# 

write_text 'livemanrc.md', << "END";
# OPTIONS

My custom description.

* [X] with-version
END

Liveman::RC->new->load->update;

my $upd = read_text 'livemanrc.md';

local ($::_g0 = do {$upd =~ /My custom description/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$upd =~ /My custom description/ # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$upd =~ /\* \[X\] with-version/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$upd =~ /\* \[X\] with-version/ # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$upd =~ /\* \[ \] without-diff/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$upd =~ /\* \[ \] without-diff/ # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Повторный вызов `update` идемпотентен:
# 

my $before = read_text 'livemanrc.md';

Liveman::RC->new->load->update;

my $after = read_text 'livemanrc.md';

local ($::_g0 = do {$before eq $after}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$before eq $after  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# # AUTHOR
# 
# Yaroslav O. Kosmina <dart@cpan.org>
# 
# # LICENSE
# 
# ⚖ **GPLv3**
# 
# # COPYRIGHT
# 
# The Liveman::RC module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.

	::done_testing;
};

::done_testing;
