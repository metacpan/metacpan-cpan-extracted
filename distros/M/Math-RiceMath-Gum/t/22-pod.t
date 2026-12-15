#!/usr/bin/env perl
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find   ();
use File::Spec   ();
use FindBin      qw($Bin);
use Pod::Checker ();

my $root = File::Spec->catdir( $Bin,  File::Spec->updir );
my $lib  = File::Spec->catdir( $root, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Gum.pm) );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot read $path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "cannot close $path: $!";
    return $text;
}

# Pod::Checker on every module.
my @modules;
File::Find::find(
    { wanted => sub { push @modules, $File::Find::name if m{[.]pm\z}x }, no_chdir => 1 }, $lib );
@modules = sort @modules;
ok( scalar @modules, 'found modules under lib/' );
for my $file (@modules) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "cannot open devnull: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "cannot close devnull: $!";
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "Pod::Checker clean: $file" );
}

# Required sections in order.
my $text     = slurp($main);
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $text =~ m{^=head1[ ](.+?)\s*$}xmg;
is( \@found, \@required, 'Gum.pm has the 13 =head1 sections in order' );
like( $text, qr{https://justanyone[.]com}x, 'Gum.pm names https://justanyone.com' );

# Coverage of @EXPORT_OK.
require lib;
lib->import($lib);
require Math::RiceMath::Gum;
my @exports = @Math::RiceMath::Gum::EXPORT_OK;
ok( scalar @exports, 'EXPORT_OK is not empty' );
my ($functions) = $text =~ m{^=head1[ ]FUNCTIONS\n(.*?)^=head1[ ]}xms;
for my $name (@exports) {
    my ($body) = $functions =~ m{^=head2[ ]\Q$name\E\s*\n(.*?)(?=^=head2[ ]|\z)}xms;
    ok( defined $body && $body =~ m{\w{3}}x, "documented: $name" );
}

# SYNOPSIS runs.
my ($syn) = $text =~ m{^=head1[ ]SYNOPSIS\n(.*?)^=head1[ ]}xms;
my $code  = join "\n", grep {m{^(?:[ ]{4}|\t)}x} split m{\n}x, $syn;
$code =~ s{^(?:[ ]{4}|\t)}{}xmg;
ok( length $code, 'SYNOPSIS has a code block' );
unlike(
    $code,
    qr{^\s*print\s+\$(?:Math::RiceMath::Gum::)?VERSION\s*;?\s*$}xm,
    'SYNOPSIS is not only $VERSION'
);
my $script = File::Spec->catfile( File::Spec->tmpdir, "gum-synopsis-$$.pl" );
open my $out, '>', $script or croak "cannot write $script: $!";
print {$out} $code, "\n" or croak "cannot print: $!";
close $out or croak "cannot close $script: $!";
open my $pipe, '-|', $^X, "-I$lib", $script or croak "cannot run $script: $!";
my $output = do { local $/ = undef; <$pipe> };
my $closed = close $pipe;
my $status = $?;
unlink $script;
ok( $closed, 'SYNOPSIS closes cleanly' );
is( $status, 0, 'SYNOPSIS exits 0' );
ok( length $output && $output =~ m{\S}x, 'SYNOPSIS prints output' );

# Changes mentions the version.
my $version = $Math::RiceMath::Gum::VERSION;
$version =~ s{\Av}{}x;
my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists' );
like( slurp($changes), qr{\bv?\Q$version\E\b}x, 'Changes mentions the version' );

done_testing;
