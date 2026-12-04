use common::sense; use open qw/:std :utf8/;  use Carp qw//; use Cwd qw//; use File::Basename qw//; use File::Find qw//; use File::Slurper qw//; use File::Spec qw//; use File::Path qw//; use Scalar::Util qw//;  use Test::More 0.98;  BEGIN { 	$SIG{__DIE__} = sub { 		my ($msg) = @_; 		if(ref $msg) { 			$msg->{STACKTRACE} = Carp::longmess "?" if "HASH" eq Scalar::Util::reftype $msg; 			die $msg; 		} else { 			die Carp::longmess defined($msg)? $msg: "undef" 		} 	}; 	 	my $t = File::Slurper::read_text(__FILE__); 	 	my @dirs = File::Spec->splitdir(File::Basename::dirname(Cwd::abs_path(__FILE__))); 	my $project_dir = File::Spec->catfile(@dirs[0..$#dirs-2]); 	my $project_name = $dirs[$#dirs-2]; 	my @test_dirs = @dirs[$#dirs-2+2 .. $#dirs];  	my $live_root = File::Spec->catdir($ENV{LIVEMAN_TMPDIR} // File::Spec->tmpdir, '.liveman'); 	$ENV{TMPDIR} = $live_root;  	my $dir_for_tests = File::Spec->catfile($live_root, $project_name, join("!", @test_dirs, File::Basename::basename(__FILE__))); 	 	my $cwd = Cwd::abs_path(Cwd::getcwd); 	my $target = Cwd::abs_path($dir_for_tests) // ''; 	chdir File::Spec->rootdir if length $target && index($cwd, $target) == 0; 	if(-e $dir_for_tests) { 		File::Find::find(sub { chmod 0700, $_ if !/^\.{1,2}\z/ }, $dir_for_tests) if -d $dir_for_tests; 		File::Path::rmtree($dir_for_tests); 	} 	File::Path::mkpath($dir_for_tests); 	 	chdir $dir_for_tests or die "chdir $dir_for_tests: $!"; 	 	push @INC, "$project_dir/lib", "lib"; 	 	$ENV{PROJECT_DIR} = $project_dir; 	$ENV{DIR_FOR_TESTS} = $dir_for_tests; 	 	while($t =~ /^#\@> (.*)\n((#>> .*\n)*)#\@< EOF\n/gm) { 		my ($file, $code) = ($1, $2); 		$code =~ s/^#>> //mg; 		File::Path::mkpath(File::Basename::dirname($file)); 		File::Slurper::write_text($file, $code); 	} }   use String::Diff qw//; use Data::Dumper qw//; use Term::ANSIColor qw//;  { 	my $white = Term::ANSIColor::color('BRIGHT_WHITE'); 	my $red = Term::ANSIColor::color('BRIGHT_RED'); 	my $green = Term::ANSIColor::color('BRIGHT_GREEN'); 	my $reset = Term::ANSIColor::color('RESET'); 	my @diff = ( 		remove_open => "$white\[$red", 		remove_close => "$white]$reset", 		append_open => "$white\{$green", 		append_close => "$white}$reset", 	); 	 	sub _string_diff { 		my ($got, $expected, $chunk) = @_; 		$got = substr($got, 0, length $expected) if $chunk == 1; 		$got = substr($got, -length $expected) if $chunk == -1; 		String::Diff::diff_merge($got, $expected, @diff) 	} 	 	sub _struct_diff { 		my ($got, $expected) = @_; 		String::Diff::diff_merge( 			Data::Dumper->new([$got], ['diff'])->Indent(0)->Useqq(1)->Dump, 			Data::Dumper->new([$expected], ['diff'])->Indent(0)->Useqq(1)->Dump, 			@diff 		) 	} }  # 
# # NAME
# 
# Liveman::Project - создать новый Perl-репозиторий
# 
# # SYNOPSIS
# 
subtest 'SYNOPSIS' => sub { 
use Liveman::Project;

my $liveman_project = Liveman::Project->new;

local ($::_g0 = do {ref $liveman_project}, $::_e0 = "Liveman::Project"); ::ok $::_g0 eq $::_e0, 'ref $liveman_project  # => Liveman::Project' or ::diag ::_string_diff($::_g0, $::_e0); undef $::_g0; undef $::_e0;

# 
# # DESCRIPTION
# 
# Создает новый Perl-репозиторий.
# 
# # SUBROUTINES/METHODS
# 
# ## new (@params)
# 
# Конструктор.
# 
# ## make ()
# 
# Создаёт новый проект.
# 
# ## minil_toml ()
# 
# Создаёт файл `minil.toml`.
# 
# ## cpanfile ()
# 
# Создаёт `cpanfile`.
# 
# ## mkpm ()
# 
# Создает главный модуль.
# 
# ## license ()
# 
# Создаёт лицензию.
# 
# ## warnings ()
# 
# Проверяет проект на ошибки и распечатывает их в STDOUT.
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
# The Liveman::Project module is copyright © 2023 Yaroslav O. Kosmina. Rusland. All rights reserved.

	::done_testing;
};

::done_testing;
