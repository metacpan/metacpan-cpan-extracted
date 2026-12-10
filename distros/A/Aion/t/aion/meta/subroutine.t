use common::sense; use open qw/:std :utf8/;  use Carp qw//; use Cwd qw//; use File::Basename qw//; use File::Find qw//; use File::Slurper qw//; use File::Spec qw//; use File::Path qw//; use Scalar::Util qw//;  use Test::More 0.98;  BEGIN { 	$SIG{__DIE__} = sub { 		my ($msg) = @_; 		if(ref $msg) { 			$msg->{STACKTRACE} = Carp::longmess "?" if "HASH" eq Scalar::Util::reftype $msg; 			die $msg; 		} else { 			die Carp::longmess defined($msg)? $msg: "undef" 		} 	}; 	 	my $t = File::Slurper::read_text(__FILE__); 	 	my @dirs = File::Spec->splitdir(File::Basename::dirname(Cwd::abs_path(__FILE__))); 	my $project_dir = File::Spec->catfile(@dirs[0..$#dirs-3]); 	my $project_name = $dirs[$#dirs-3]; 	my @test_dirs = @dirs[$#dirs-3+2 .. $#dirs];  	my $live_root = File::Spec->catdir($ENV{LIVEMAN_TMPDIR} // File::Spec->tmpdir, '.liveman'); 	$ENV{TMPDIR} = $live_root;  	my $dir_for_tests = File::Spec->catfile($live_root, $project_name, join("!", @test_dirs, File::Basename::basename(__FILE__))); 	 	my $cwd = Cwd::abs_path(Cwd::getcwd); 	my $target = Cwd::abs_path($dir_for_tests) // ''; 	chdir File::Spec->rootdir if length $target && index($cwd, $target) == 0; 	if(-e $dir_for_tests) { 		File::Find::find(sub { chmod 0700, $_ if !/^\.{1,2}\z/ }, $dir_for_tests) if -d $dir_for_tests; 		File::Path::rmtree($dir_for_tests); 	} 	File::Path::mkpath($dir_for_tests); 	 	chdir $dir_for_tests or die "chdir $dir_for_tests: $!"; 	 	push @INC, "$project_dir/lib", "lib"; 	 	$ENV{PROJECT_DIR} = $project_dir; 	$ENV{DIR_FOR_TESTS} = $dir_for_tests; 	 	while($t =~ /^#\@> (.*)\n((#>> .*\n)*)#\@< EOF\n/gm) { 		my ($file, $code) = ($1, $2); 		$code =~ s/^#>> //mg; 		File::Path::mkpath(File::Basename::dirname($file)); 		File::Slurper::write_text($file, $code); 	} }   use String::Diff qw//; use Data::Dumper qw//; use Term::ANSIColor qw//;  { 	my $white = Term::ANSIColor::color('BRIGHT_WHITE'); 	my $red = Term::ANSIColor::color('BRIGHT_RED'); 	my $green = Term::ANSIColor::color('BRIGHT_GREEN'); 	my $reset = Term::ANSIColor::color('RESET'); 	my @diff = ( 		remove_open => "$white\[$red", 		remove_close => "$white]$reset", 		append_open => "$white\{$green", 		append_close => "$white}$reset", 	); 	 	sub _string_diff { 		my ($got, $expected, $chunk) = @_; 		$got = substr($got, 0, length $expected) if $chunk == 1; 		$got = substr($got, -length $expected) if $chunk == -1; 		String::Diff::diff_merge($got, $expected, @diff) 	} 	 	sub _struct_diff { 		my ($got, $expected) = @_; 		String::Diff::diff_merge( 			Data::Dumper->new([$got], ['diff'])->Indent(0)->Useqq(1)->Dump, 			Data::Dumper->new([$expected], ['diff'])->Indent(0)->Useqq(1)->Dump, 			@diff 		) 	} }  # 
# # NAME
# 
# Aion::Meta::Subroutine - описывает функцию с сигнатурой
# 
# # SYNOPSIS
# 
subtest 'SYNOPSIS' => sub { 
use Aion::Types qw(Int);
use Aion::Meta::Subroutine;

my $subroutine = Aion::Meta::Subroutine->new(
	pkg => 'My::Package',
	subname => 'my_subroutine',
	signature => [Int, Int],
	referent => undef,
);

local ($::_g0 = do {$subroutine->stringify}, $::_e0 = "my_subroutine(Int => Int) of My::Package"); ::ok $::_g0 eq $::_e0, '$subroutine->stringify  # => my_subroutine(Int => Int) of My::Package' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# # DESCRIPTION
# 
# Служит для объявления требуемой функции в интерфейсах и обстрактных классах.
# При этом `referent ~~ Undef`.
# 
# А так же создаёт функцию-обёртку проверяющую сигнатуру.
# 
# # SUBROUTINES
# 
# ## new (%args)
# 
# Конструктор.
# 
# ## wrap_sub ()
# 
# Создаёт функцию-обёртку проверяющую сигнатуру.
# 
# ## compare ($subroutine)
# 
# Сверяет свою (ожидаемую) сигнатуру с объявленной у функции в модуле и выбрасывает исключение, если сигнатуры не совпадают.
# 
# Но вторая сигнатура может иметь суженные типы.
# 
::done_testing; }; subtest 'compare ($subroutine)' => sub { 
use Aion::Types;
use Aion::Meta::Subroutine;

my $x1 = Aion::Meta::Subroutine->new(pkg => 'ExCompare', subname => 'x1', signature => [Num() => Any]);
my $x2 = Aion::Meta::Subroutine->new(pkg => 'ExCompare', subname => 'x2', signature => [Int() => Str]);

local ($::_g0 = do {Int <= Num}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, 'Int <= Num # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {Str <= Any}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, 'Str <= Any # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

$x1->compare($x2);
eval {$x2->compare($x1);}; local ($::_g0 = $@, $::_e0 = 'Signature mismatch: x2(Int => Str) of ExCompare <=> x1(Num => Any) of ExCompare'); ok defined($::_g0) && $::_g0 =~ /^${\quotemeta $::_e0}/, '$x2->compare($x1); # @-> Signature mismatch: x2(Int => Str) of ExCompare <=> x1(Num => Any) of ExCompare' or ::diag ::_string_diff($::_g0, $::_e0, 1); undef $::_g0; undef $::_e0;

my $x3 = Aion::Meta::Subroutine->new(pkg => 'ExCompare', subname => 'x3', signature => [Str() => Any]);

local ($::_g0 = do {Str <= Num}, $::_e0 = do {""}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, 'Str <= Num # -> ""' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

eval {$x1->compare($x3);}; local ($::_g0 = $@, $::_e0 = 'Signature mismatch: x1(Num => Any) of ExCompare <=> x3(Str => Any) of ExCompare'); ok defined($::_g0) && $::_g0 =~ /^${\quotemeta $::_e0}/, '$x1->compare($x3); # @-> Signature mismatch: x1(Num => Any) of ExCompare <=> x3(Str => Any) of ExCompare' or ::diag ::_string_diff($::_g0, $::_e0, 1); undef $::_g0; undef $::_e0;

# 
# ## stringify ()
# 
# Строковое описание функции.
# 
# ## pkg ()
# 
# Возвращает имя пакета, в котором объявлена функция.
# 
# ## subname ()
# 
# Возвращает имя функции.
# 
# ## signature ()
# 
# Возвращает сигнатуру функции.
# 
# ## referent ()
# 
# Возвращает ссылку на оригинальную функцию.
# 
# ## wrapsub ()
# 
# Возвращает функцию-обёртку проверяющую сигнатуру.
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
# The Aion::Meta::Subroutine module is copyright © 2025 Yaroslav O. Kosmina. Rusland. All rights reserved.

	::done_testing;
};

::done_testing;
