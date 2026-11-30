#!/usr/bin/env perl
use strict;
use warnings;
use Config;
use Cwd qw(abs_path getcwd);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;

my $prefix = shift // die "Usage: $0 INSTALL_BASE\n";
die "Unexpected arguments\n" if @ARGV;
$prefix = abs_path($prefix) // die "No such prefix: $prefix\n";
my $lib = File::Spec->catdir($prefix, 'lib', 'perl5');
die "No installed Perl library at $lib\n" unless -d $lib;
my @tests = map { File::Spec->catfile($FindBin::Bin, '..', 't', $_) }
    qw(00-load.t 01-native.t);
@tests = map { abs_path($_) } @tests;

my $work = tempdir(CLEANUP => 1);
my $old = getcwd();
chdir $work or die "chdir $work: $!";
local $ENV{PERL5LIB} = join $Config{path_sep},
    $lib, grep { length } ($ENV{PERL5LIB} // '');
local $ENV{PERL5OPT} = '';
local $ENV{SDL3_NATIVE_TEST_PREFIX} = $prefix;

my $check = <<'PERL';
use Cwd qw(abs_path);
use File::Spec;
use Alien::SDL3::Native;
my $prefix = abs_path($ENV{SDL3_NATIVE_TEST_PREFIX});
my $module = abs_path($INC{'Alien/SDL3/Native.pm'});
my $relative = File::Spec->abs2rel($module, $prefix);
die "Wrong Alien::SDL3::Native loaded: $module\n"
    if File::Spec->file_name_is_absolute($relative)
    || $relative =~ /^\.\.(?:[\\\/]|$)/;
print "Loaded installed module: $module\n";
if (Alien::SDL3::Native->install_type eq 'share') {
    my $dist = abs_path(Alien::SDL3::Native->dist_dir);
    my $rel = File::Spec->abs2rel($dist, $prefix);
    die "Wrong native share directory: $dist\n"
        if File::Spec->file_name_is_absolute($rel) || $rel =~ /^\.\.(?:[\\\/]|$)/;
    print "Native share directory: $dist\n";
}
PERL
my $status = system($^X, '-e', $check);
if ($status == 0) {
    $status = system($^X, '-MTest::Harness', '-e', 'runtests(@ARGV)', @tests);
}
chdir $old or die "chdir $old: $!";
die "Installed distribution test failed (status $status)\n" if $status != 0;
print "Installed distribution test passed.\n";
