package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Find     qw(find);
use ExtUtils::MakeMaker;
use ExtUtils::Manifest qw(maniread);
use CPAN::Meta::Validator;
use CPAN::Meta;
use version;
my $dist     = dirname( dirname( abs_path(__FILE__) ) );
my $manifest = maniread("$dist/MANIFEST");
my @listed   = grep { !/\A(?:MY)?META[.](?:json|yml)\z/x } keys %{$manifest};
my @actual;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $path = substr $File::Find::name, length($dist) + 1;
            push @actual, $path
                if $path !~ /\A(?:blib\/|Makefile\z|pm_to_blib\z|(?:MY)?META[.])/x;
        }
    },
    $dist
);
is( [ sort @actual ], [ sort @listed ], 'MANIFEST matches distribution files' );
my $version = MM->parse_version("$dist/lib/Math/RiceMath/Roots.pm");
ok( version::is_strict($version), 'strict CPAN version' );
is( $version, 'v0.1.2', 'distribution version' );
if ( -f "$dist/../Cargo.toml" ) {
    open my $cargo, '<', "$dist/../Cargo.toml" or croak $!;
    my ($native) = map { /\Aversion \s* = \s* "([^"]+)"/x ? $1 : () } <$cargo>;
    close $cargo or croak $!;
    ( my $plain = $version ) =~ s/\Av//x;
    is( $plain, $native, 'C and distribution match Cargo version' );
}
if ( -f "$dist/META.json" ) {
    my $meta = CPAN::Meta->load_file("$dist/META.json");
    is( $meta->meta_spec_version, 2,                                     'metadata uses spec 2' );
    is( [ $meta->authors ],       ['Kevin J. Rice <info@ricemath.com>'], 'metadata author' );
    is( [ $meta->license ],       [qw(mit apache_2_0)],                  'dual license' );
    my $validator = CPAN::Meta::Validator->new( $meta->as_struct );
    ok( $validator->is_valid, 'valid CPAN metadata' );
    my $resources = $meta->resources;
    is( $resources->{repository}{web}, 'https://github.com/ricemath/ricemath-roots', 'repository' );
    like( $resources->{homepage},        qr{/docs/perl[.]md\z}x, 'homepage' );
    like( $resources->{bugtracker}{web}, qr{/issues\z}x,         'bugtracker' );
}
if ( -e "$dist/../.git" ) {
    my $workflow = "$dist/../.github/workflows/cpan.yml";
    ok( -f $workflow, 'CPAN workflow exists' );
    open my $yml, '<', $workflow or croak $!;
    my $text = do { local $/ = undef; <$yml> };
    close $yml or croak $!;
    like(
        $text,
        qr/tags:\s*\[\s*"v[*]",\s*"perl-v[*]"\s*\]/x,
        'workflow triggers on v* and perl-v* tags'
    );
    like( $text, qr/^\s*workflow_dispatch:/mx, 'workflow has manual trigger' );
    like( $text, qr/environment:\s*cpan/x,     'upload uses environment cpan' );
    like(
        $text,
        qr{fastapi[.]metacpan[.]org/v1/release/Math-RiceMath-Roots}x,
        'workflow checks MetaCPAN for duplicates'
    );
    like( $text, qr/github[.]event_name\s*==\s*'push'/x, 'upload is gated on push events' );
    like( $text, qr{startsWith\(github[.]ref,\s*'refs/tags/v'\)}x, 'upload is gated on v tags' );
    like(
        $text,
        qr{startsWith\(github[.]ref,\s*'refs/tags/perl-v'\)}x,
        'upload is gated on perl-v tags'
    );
    like( $text, qr/if:\s*\$\{\{[^\n]*github[.]event_name/x,
        'publish job runs only on tag pushes' );
    like( $text, qr/PAUSE_USER/x,       'upload reads PAUSE_USER secret' );
    like( $text, qr/PAUSE_PASSWORD/x,   'upload reads PAUSE_PASSWORD secret' );
    like( $text, qr/cpan-upload\s+-u/x, 'workflow uploads with cpan-upload' );
}
done_testing();
1;
