use common::sense; use open qw/:std :utf8/;  use Carp qw//; use Cwd qw//; use File::Basename qw//; use File::Find qw//; use File::Slurper qw//; use File::Spec qw//; use File::Path qw//; use Scalar::Util qw//;  use Test::More 0.98;  BEGIN { 	$SIG{__DIE__} = sub { 		my ($msg) = @_; 		if(ref $msg) { 			$msg->{STACKTRACE} = Carp::longmess "?" if "HASH" eq Scalar::Util::reftype $msg; 			die $msg; 		} else { 			die Carp::longmess defined($msg)? $msg: "undef" 		} 	}; 	 	my $t = File::Slurper::read_text(__FILE__); 	 	my @dirs = File::Spec->splitdir(File::Basename::dirname(Cwd::abs_path(__FILE__))); 	my $project_dir = File::Spec->catfile(@dirs[0..$#dirs-2]); 	my $project_name = $dirs[$#dirs-2]; 	my @test_dirs = @dirs[$#dirs-2+2 .. $#dirs];  	my $live_root = File::Spec->catdir($ENV{LIVEMAN_TMPDIR} // File::Spec->tmpdir, '.liveman'); 	$ENV{TMPDIR} = $live_root;  	my $dir_for_tests = File::Spec->catfile($live_root, $project_name, join("!", @test_dirs, File::Basename::basename(__FILE__))); 	 	my $cwd = Cwd::abs_path(Cwd::getcwd); 	my $target = Cwd::abs_path($dir_for_tests) // ''; 	chdir File::Spec->rootdir if length $target && index($cwd, $target) == 0; 	if(-e $dir_for_tests) { 		File::Find::find(sub { chmod 0700, $_ if !/^\.{1,2}\z/ }, $dir_for_tests) if -d $dir_for_tests; 		File::Path::rmtree($dir_for_tests); 	} 	File::Path::mkpath($dir_for_tests); 	 	chdir $dir_for_tests or die "chdir $dir_for_tests: $!"; 	 	push @INC, "$project_dir/lib", "lib"; 	 	$ENV{PROJECT_DIR} = $project_dir; 	$ENV{DIR_FOR_TESTS} = $dir_for_tests; 	 	while($t =~ /^#\@> (.*)\n((#>> .*\n)*)#\@< EOF\n/gm) { 		my ($file, $code) = ($1, $2); 		$code =~ s/^#>> //mg; 		File::Path::mkpath(File::Basename::dirname($file)); 		File::Slurper::write_text($file, $code); 	} }   use String::Diff qw//; use Data::Dumper qw//; use Term::ANSIColor qw//;  { 	my $white = Term::ANSIColor::color('BRIGHT_WHITE'); 	my $red = Term::ANSIColor::color('BRIGHT_RED'); 	my $green = Term::ANSIColor::color('BRIGHT_GREEN'); 	my $reset = Term::ANSIColor::color('RESET'); 	my @diff = ( 		remove_open => "$white\[$red", 		remove_close => "$white]$reset", 		append_open => "$white\{$green", 		append_close => "$white}$reset", 	); 	 	sub _string_diff { 		my ($got, $expected, $chunk) = @_; 		$got = substr($got, 0, length $expected) if $chunk == 1; 		$got = substr($got, -length $expected) if $chunk == -1; 		String::Diff::diff_merge($got, $expected, @diff) 	} 	 	sub _struct_diff { 		my ($got, $expected) = @_; 		String::Diff::diff_merge( 			Data::Dumper->new([$got], ['diff'])->Indent(0)->Useqq(1)->Dump, 			Data::Dumper->new([$expected], ['diff'])->Indent(0)->Useqq(1)->Dump, 			@diff 		) 	} }  # 
# # NAME
# 
# Liveman::CoverBadge - создаёт SVG-бэйдж покрытия из отчёта html и сохраняет его в файл
# 
# # SYNOPSIS
# 
subtest 'SYNOPSIS' => sub { 
use Liveman::CoverBadge;

my $cover_badge = Liveman::CoverBadge->new;

local ($::_g0 = do {$cover_badge->{coverage_html}}, $::_e0 = "cover_db/coverage.html"); ::ok $::_g0 eq $::_e0, '$cover_badge->{coverage_html}  # => cover_db/coverage.html' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->{badge_path}}, $::_e0 = "doc/badges/total.svg"); ::ok $::_g0 eq $::_e0, '$cover_badge->{badge_path}     # => doc/badges/total.svg' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# # DESCRIPTION
# 
# Модуль читает процент покрытия из html-отчёта `Devel::Cover` (`cover_db/coverage.html`), рисует SVG-бэйдж `coverage XX%` с цветом по порогу и сохраняет его в `doc/badges/total.svg`.
# 
# Цвет зависит от покрытия:
# 
# * `>= 90` – `#00FA9A` (зелёный);
# * `>= 80` – `#ADFF2F` (жёлто-зелёный);
# * `>= 70` – `#FFFF00` (жёлтый);
# * иначе – `#DC143C` (красный).
# 
# Модуль используется автоматически в `Liveman::tests` после прогона тестов с покрытием.
# 
# # SUBROUTINES
# 
# ## new (%param)
# 
# Конструктор. Задаёт пути по умолчанию и шаблон SVG:
# 
# * `coverage_html` – путь к html-отчёту (по умолчанию `cover_db/coverage.html`);
# * `badge_path` – путь к файлу бэйджа (по умолчанию `doc/badges/total.svg`);
# * `template` – SVG-шаблон с плейсхолдерами `$LEFT`, `$RIGHT`, `$COLOR`, `$FILL`.
# 
::done_testing; }; subtest 'new (%param)' => sub { 
my $cover_badge = Liveman::CoverBadge->new;

local ($::_g0 = do {$cover_badge->{coverage_html}}, $::_e0 = "cover_db/coverage.html"); ::ok $::_g0 eq $::_e0, '$cover_badge->{coverage_html}  # => cover_db/coverage.html' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->{badge_path}}, $::_e0 = "doc/badges/total.svg"); ::ok $::_g0 eq $::_e0, '$cover_badge->{badge_path}     # => doc/badges/total.svg' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Можно переопределить пути:
# 

my $cover_badge = Liveman::CoverBadge->new(badge_path => 'doc/cover.svg');

local ($::_g0 = do {$cover_badge->{badge_path}}, $::_e0 = "doc/cover.svg"); ::ok $::_g0 eq $::_e0, '$cover_badge->{badge_path}  # => doc/cover.svg' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# ## svg ($percentage)
# 
# Возвращает строку SVG-бэйджа для заданного процента покрытия. Цвет выбирается по порогу.
# 
::done_testing; }; subtest 'svg ($percentage)' => sub { 
my $cover_badge = Liveman::CoverBadge->new;

my $svg = $cover_badge->svg(95);
local ($::_g0 = do {$svg =~ /coverage/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$svg =~ /coverage/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$svg =~ /95%/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$svg =~ /95%/       # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$svg =~ /#00FA9A/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$svg =~ /#00FA9A/   # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Пороги цвета:
# 

my $cover_badge = Liveman::CoverBadge->new;

local ($::_g0 = do {$cover_badge->svg(90) =~ /#00FA9A/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->svg(90) =~ /#00FA9A/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->svg(89) =~ /#ADFF2F/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->svg(89) =~ /#ADFF2F/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->svg(80) =~ /#ADFF2F/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->svg(80) =~ /#ADFF2F/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->svg(79) =~ /#FFFF00/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->svg(79) =~ /#FFFF00/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->svg(70) =~ /#FFFF00/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->svg(70) =~ /#FFFF00/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$cover_badge->svg(69) =~ /#DC143C/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->svg(69) =~ /#DC143C/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# ## load ()
# 
# Считывает html-отчёт покрытия и сохраняет процент в `coverage`.
# 
# File cover_db/coverage.html:
#@> cover_db/coverage.html
#>> <table><tfoot><tr><td>Total coverage</td><td class="pc">75.5</td></tr></tfoot></table>
#@< EOF
# 
::done_testing; }; subtest 'load ()' => sub { 
my $cover_badge = Liveman::CoverBadge->new->load;

local ($::_g0 = do {$cover_badge->{coverage}}, $::_e0 = do {75.5}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$cover_badge->{coverage}  # -> 75.5' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# Если отчёт не содержит данных покрытия, `coverage` остаётся неопределённым.
# 
# ## save ()
# 
# Сохраняет бэйдж в `badge_path`, создавая при необходимости директории. SVG строится по уже загруженному `coverage`.
# 
::done_testing; }; subtest 'save ()' => sub { 
my $cover_badge = Liveman::CoverBadge->new->load->save;

local ($::_g0 = do {-e 'doc/badges/total.svg'}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '-e \'doc/badges/total.svg\'  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

my $badge = do { open my $f, '<', 'doc/badges/total.svg' or die $!; local $/; <$f> };
local ($::_g0 = do {$badge =~ /coverage/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$badge =~ /coverage/  # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$badge =~ /75.5%/}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$badge =~ /75.5%/     # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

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
# The Liveman::CoverBadge module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.

	::done_testing;
};

::done_testing;
