use common::sense; use open qw/:std :utf8/;  use Carp qw//; use Cwd qw//; use File::Basename qw//; use File::Find qw//; use File::Slurper qw//; use File::Spec qw//; use File::Path qw//; use Scalar::Util qw//;  use Test::More 0.98;  BEGIN { 	$SIG{__DIE__} = sub { 		my ($msg) = @_; 		if(ref $msg) { 			$msg->{STACKTRACE} = Carp::longmess "?" if "HASH" eq Scalar::Util::reftype $msg; 			die $msg; 		} else { 			die Carp::longmess defined($msg)? $msg: "undef" 		} 	}; 	 	my $t = File::Slurper::read_text(__FILE__); 	 	my @dirs = File::Spec->splitdir(File::Basename::dirname(Cwd::abs_path(__FILE__))); 	my $project_dir = File::Spec->catfile(@dirs[0..$#dirs-3]); 	my $project_name = $dirs[$#dirs-3]; 	my @test_dirs = @dirs[$#dirs-3+2 .. $#dirs];  	my $live_root = File::Spec->catdir($ENV{LIVEMAN_TMPDIR} // File::Spec->tmpdir, '.liveman'); 	$ENV{TMPDIR} = $live_root;  	my $dir_for_tests = File::Spec->catfile($live_root, $project_name, join("!", @test_dirs, File::Basename::basename(__FILE__))); 	 	my $cwd = Cwd::abs_path(Cwd::getcwd); 	my $target = Cwd::abs_path($dir_for_tests) // ''; 	chdir File::Spec->rootdir if length $target && index($cwd, $target) == 0; 	if(-e $dir_for_tests) { 		File::Find::find(sub { chmod 0700, $_ if !/^\.{1,2}\z/ }, $dir_for_tests) if -d $dir_for_tests; 		File::Path::rmtree($dir_for_tests); 	} 	File::Path::mkpath($dir_for_tests); 	 	chdir $dir_for_tests or die "chdir $dir_for_tests: $!"; 	 	push @INC, "$project_dir/lib", "lib"; 	 	$ENV{PROJECT_DIR} = $project_dir; 	$ENV{DIR_FOR_TESTS} = $dir_for_tests; 	 	while($t =~ /^#\@> (.*)\n((#>> .*\n)*)#\@< EOF\n/gm) { 		my ($file, $code) = ($1, $2); 		$code =~ s/^#>> //mg; 		File::Path::mkpath(File::Basename::dirname($file)); 		File::Slurper::write_text($file, $code); 	} }   use String::Diff qw//; use Data::Dumper qw//; use Term::ANSIColor qw//;  { 	my $white = Term::ANSIColor::color('BRIGHT_WHITE'); 	my $red = Term::ANSIColor::color('BRIGHT_RED'); 	my $green = Term::ANSIColor::color('BRIGHT_GREEN'); 	my $reset = Term::ANSIColor::color('RESET'); 	my @diff = ( 		remove_open => "$white\[$red", 		remove_close => "$white]$reset", 		append_open => "$white\{$green", 		append_close => "$white}$reset", 	); 	 	sub _string_diff { 		my ($got, $expected, $chunk) = @_; 		$got = substr($got, 0, length $expected) if $chunk == 1; 		$got = substr($got, -length $expected) if $chunk == -1; 		String::Diff::diff_merge($got, $expected, @diff) 	} 	 	sub _struct_diff { 		my ($got, $expected) = @_; 		String::Diff::diff_merge( 			Data::Dumper->new([$got], ['diff'])->Indent(0)->Useqq(1)->Dump, 			Data::Dumper->new([$expected], ['diff'])->Indent(0)->Useqq(1)->Dump, 			@diff 		) 	} }  # # NAME
# 
# Aion::Type::Lim - граница со смещением для интервалов
# 
# # SYNOPSIS
# 
subtest 'SYNOPSIS' => sub { 
use Aion::Type::Lim;

local ($::_g0 = do {Aion::Type::Lim->from(5)}, $::_e0 = "Closed[5]"); ::ok $::_g0 eq $::_e0, 'Aion::Type::Lim->from(5) # => Closed[5]' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {Aion::Type::Lim->from(5)->inc}, $::_e0 = "Opened[5]"); ::ok $::_g0 eq $::_e0, 'Aion::Type::Lim->from(5)->inc # => Opened[5]' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {Aion::Type::Lim->from(5)->dec}, $::_e0 = "Opened[5]"); ::ok $::_g0 eq $::_e0, 'Aion::Type::Lim->from(5)->dec # => Opened[5]' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

my $five_min = Aion::Type::Lim->from(5)->dec;
my $five_max = Aion::Type::Lim->from(5)->inc;

local ($::_g0 = do {$five_min == 5}, $::_e0 = do {""}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$five_min == 5 # -> ""' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$five_min < 5}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$five_min < 5 # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;
local ($::_g0 = do {$five_max > 5}, $::_e0 = do {1}); ::ok defined($::_g0) == defined($::_e0) && $::_g0 eq $::_e0, '$five_max > 5 # -> 1' or ::diag ::_struct_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# # DESCRIPTION
# 
# Предназначен для создания открытых границ в `Range[from, to]`.
# 
# Переопределяет оператор сравнения `<=>` из которого выводятся остальные операторы сравнения: `<`, `>`, `<=`, `>=`, `==`, `!=`.
# 
# # SUBROUTINES
# 
# ## from ($cls, $lim)
# 
# Конструктор.
# 
# ## dec ()
# 
# Уменьшает сдвиг.
# 
# ## inc ()
# 
# Увеличивает сдвиг.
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
# The Aion::Type::Lim module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.

	::done_testing;
};

::done_testing;
