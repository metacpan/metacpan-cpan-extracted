#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use File::Find   qw(find);
use FindBin      qw($RealBin);
use IPC::Cmd     qw(run);
use Pod::Checker ();
use lib "$RealBin/../lib";
use Math::RiceMath::Conv      ();
use Math::RiceMath::Conv::FFI ();

my $dist = "$RealBin/..";
my $lib  = "$dist/lib";

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;
    return $text;
}

my ( undef, $pod ) = split /\n__END__\n/x, slurp("$lib/Math/RiceMath/Conv.pm"), 2;
$pod //= q{};

my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $File::Find::name if -f $_ && /\.pm\z/x; },
    },
    $lib,
);
for my $path ( sort @modules ) {
    my $diagnostics = q{};
    open my $output, '>', \$diagnostics;
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $path, $output );
    close $output;
    is $checker->num_errors,   0, "$path has no errors"   or diag $diagnostics;
    is $checker->num_warnings, 0, "$path has no warnings" or diag $diagnostics;
}

my @required = (
    qw(NAME VERSION SYNOPSIS DESCRIPTION INSTALLATION EXPORTS FUNCTIONS ERRORS),
    'NUMBER TYPES AND ACCURACY',
    'SEE ALSO', 'SUPPORT', 'AUTHOR', 'COPYRIGHT AND LICENSE',
);
my @headings = $pod =~ /^=head1\s+([^\n]+)$/gmx;
is \@headings, \@required, 'all 13 sections in order';
like $pod, qr{https://justanyone\.com}x, 'author home page is present';

my %sections = $pod =~ /^=head2\s+(\w+)\s*\n(.*?)(?=^=head[12]\s|^=cut\b|\z)/gmsx;
for my $name (@Math::RiceMath::Conv::EXPORT_OK) {
    like $sections{$name} // q{}, qr/\S/x, "$name has a non-empty head2 section";
}

my ($section) = $pod =~ /^=head1\s+SYNOPSIS\s*\n(.*?)(?=^=head1\s|\z)/msx;
ok defined $section, 'SYNOPSIS found';
my @blocks = $section =~ /((?:^[ \t]+[^\n]*\n|^\n)+)/gmx;
my $code   = join q{}, grep {/\S/x} @blocks;
$code =~ s/^[ \t]{4}//gmx;
unlike $code, qr/\$VERSION/x, 'example does not just print VERSION';
my @calls = grep { $code =~ /\b\Q$_\E\s*\(/x } @Math::RiceMath::Conv::EXPORT_OK;
ok @calls >= 2, 'at least two public functions are called';

SKIP: {
    my $found = eval { Math::RiceMath::Conv::FFI::library_path() };
    skip 'no native library on this machine', 2
        if !defined $found && !length( $ENV{RICEMATH_CONV_LIB} // q{} );
    my ( $success, $error, undef, $stdout, $stderr )
        = run( command => [ $^X, "-I$lib", '-e', $code ], timeout => 20 );
    ok $success, 'SYNOPSIS exits zero' or diag join q{}, $error // q{}, @{ $stderr // [] };
    like join( q{}, @{ $stdout // [] } ), qr/\S/x, 'SYNOPSIS prints results';
}

ok -f "$dist/Changes", 'Changes exists';
my $version = $Math::RiceMath::Conv::VERSION =~ s/\Av//rx;
like slurp("$dist/Changes"), qr/^v?\Q$version\E(?:\s|\z)/mx, 'current version is recorded';

done_testing;
