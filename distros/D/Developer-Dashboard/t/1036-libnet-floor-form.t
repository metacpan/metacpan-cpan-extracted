use strict;
use warnings;

use FindBin;
use File::Spec;
use Test::More;

# The libnet floor pins. Release 6.37 declares the item 63
# security floor as a prerequisite on the bare name libnet in
# cpanfile, Makefile.PL and dist.ini. libnet is a distribution
# name, not a module name: no module called libnet exists on
# CPAN, so cpanm can never resolve the prerequisite and the
# install bails out for every installer. The floor itself is
# right (libnet 3.17 is the current release); the declared
# form is wrong. The correction declares the same floor
# through Net::Cmd, a module the libnet distribution provides
# whose version tracks the distribution, so Net::Cmd 3.17 is
# libnet 3.17 in a form cpanm can check. These pins fail on
# the bare-name declarations and pass on the module form,
# with the rest of the verified floor set held unchanged.

my $root = File::Spec->catdir( $FindBin::Bin, '..' );

sub _read {
    my ($rel) = @_;
    my $path = File::Spec->catfile( $root, $rel );
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

sub _cpanfile_reqs {
    my ($text) = @_;
    my %req;
    while ( $text =~ /requires\s+'([^']+)'\s*,\s*'([^']+)'/g ) {
        $req{$1} = $2;
    }
    return \%req;
}

sub _makefile_pl_reqs {
    my ($text) = @_;
    my %req;
    while ( $text =~ /'([^']+)'\s*=>\s*'([^']+)'/g ) {
        $req{$1} = $2;
    }
    if ( $text =~ /MIN_PERL_VERSION\s*=>\s*'([^']+)'/ ) {
        $req{perl} = $1;
    }
    return \%req;
}

sub _dist_ini_reqs {
    my ($text) = @_;
    my %req;
    my $in_prereqs = 0;
    for my $line ( split /\n/, $text ) {
        if ( $line =~ /^\[/ ) {
            $in_prereqs = ( $line =~ /^\[Prereqs\]\s*$/ ) ? 1 : 0;
            next;
        }
        next if !$in_prereqs;
        if ( $line =~ /^(\S+)\s*=\s*(\S+)\s*$/ ) {
            $req{$1} = $2;
        }
    }
    return \%req;
}

my $cpanfile = _cpanfile_reqs( _read('cpanfile') );
my $makefile = _makefile_pl_reqs( _read('Makefile.PL') );
my $distini  = _dist_ini_reqs( _read('dist.ini') );
my $install  = _read('install.sh');
my $excl     = _read('cpan-audit-exclusions.txt');

# 1. No file in the floor set declares a prerequisite on the
# bare name libnet.
ok( !exists $cpanfile->{libnet},
    'cpanfile declares no prerequisite on the bare name libnet' );
ok( !exists $makefile->{libnet},
    'Makefile.PL declares no prerequisite on the bare name libnet' );
ok( !exists $distini->{libnet},
    'dist.ini declares no prerequisite on the bare name libnet' );
ok( $install !~ /'libnet'|"libnet"|^\s*libnet\s*[= ]/m,
    'install.sh declares no prerequisite on the bare name libnet' );
ok( $excl !~ /'libnet'|"libnet"|^\s*libnet\s*[= ]/m,
    'the audit exclusions file declares no prerequisite on the bare name libnet' );

# 2. Each packaging file declares the same floor through
# Net::Cmd at 3.17, in its own syntax (parsed above).
is( $cpanfile->{'Net::Cmd'}, '3.17',
    'cpanfile declares Net::Cmd at 3.17' );
is( $makefile->{'Net::Cmd'}, '3.17',
    'Makefile.PL declares Net::Cmd at 3.17' );
is( $distini->{'Net::Cmd'}, '3.17',
    'dist.ini declares Net::Cmd at 3.17' );

# 3. The other floors are unchanged and the three files
# agree: each floor stands at its verified version in all
# three files.
my %FLOORS = (
    'Plack'   => '1.0057',
    'Dancer2' => '2.3.0',
    'JSON::XS' => '4.05',
    'Starman' => '0.4019',
);
for my $name ( sort keys %FLOORS ) {
    my $v = $FLOORS{$name};
    ok( ( $cpanfile->{$name} // '' ) eq $v
            && ( $makefile->{$name} // '' ) eq $v
            && ( $distini->{$name} // '' ) eq $v,
        "the $name floor stands at $v in cpanfile, Makefile.PL and dist.ini" );
}
ok( ( $cpanfile->{perl} // '' ) eq '5.40.5'
        && ( $makefile->{perl} // '' ) eq '5.40.5'
        && ( $distini->{perl} // '' ) eq '5.40.5',
    'the perl floor stands at 5.40.5 in cpanfile, Makefile.PL and dist.ini' );

# 4. The second unresolvable name in the released 6.37
# metadata: R483ExtraModule, a test-phase requirement the
# AutoPrereqs scanner harvested from a test file that writes
# the module itself into a temp lib and requires it. It
# stands in no source carrier; the correction tells the
# scanner to skip it in dist.ini. The skip names it in the
# section's own pattern form (an anchored name, or one
# alternative of an anchored group).
my $distini_text = _read('dist.ini');
my @skips;
my $in_auto = 0;
for my $line ( split /\n/, $distini_text ) {
    if ( $line =~ /^\[/ ) {
        $in_auto = ( $line =~ /^\[AutoPrereqs\]\s*$/ ) ? 1 : 0;
        next;
    }
    next if !$in_auto;
    if ( $line =~ /^skip\s*=\s*(\S+)\s*$/ ) {
        push @skips, $1;
    }
}
my $skip_names_extra = 0;
for my $pattern (@skips) {
    my $p = $pattern;
    $p =~ s/^\^//;
    $p =~ s/\$$//;
    my @names = ($p);
    if ( $p =~ /^\(\?:(.*)\)$/ ) {
        @names = split /\|/, $1;
    }
    $skip_names_extra = 1 if grep { $_ eq 'R483ExtraModule' } @names;
}
ok( $skip_names_extra,
    'dist.ini AutoPrereqs carries a skip naming R483ExtraModule' );
ok( !exists $cpanfile->{'R483ExtraModule'}
        && !exists $makefile->{'R483ExtraModule'}
        && !exists $distini->{'R483ExtraModule'},
    'no source carrier declares R483ExtraModule as a prerequisite' );

done_testing();

__END__

=head1 NAME

t/1036-libnet-floor-form.t - the libnet security floor is declared through Net::Cmd

=head1 PURPOSE

Pins the declared form of the item 63 libnet floor: no file
in the floor set may declare a prerequisite on the bare name
libnet, and cpanfile, Makefile.PL and dist.ini must each
declare the same floor as Net::Cmd at 3.17, with the rest of
the verified floor set unchanged and in agreement. It also
pins the second unresolvable name in the released metadata:
R483ExtraModule, which no source carrier declares, must be
named by a skip in the dist.ini AutoPrereqs section, and no
source carrier may declare it as a prerequisite.

=head1 WHY IT EXISTS

Release 6.37 cannot be installed by cpanm: it declares
requires 'libnet', '3.17', but libnet is a distribution name
and no module by that name exists, so the prerequisite can
never be resolved and the install bails out. The floor
version is correct - libnet 3.17 is the current release -
and Net::Cmd, a module the libnet distribution provides,
carries the same version, so declaring the floor through
Net::Cmd keeps the floor and makes it resolvable.

=head1 WHEN TO USE

Run whenever a security floor is raised or re-declared, or
whenever the packaging files' prerequisite sets change.

=head1 HOW TO USE

    prove -v t/1036-libnet-floor-form.t

The file parses each packaging file in its own syntax -
cpanfile requires pairs, Makefile.PL prerequisite pairs and
its minimum perl version, and the dist.ini Prereqs section -
and checks the audit exclusions file and the install script
for a bare-name declaration.

=head1 WHAT USES IT

Nothing calls this file directly. It guards the correction
of the 6.37 install failure on its TDD branch: the pins
stand red at master and go green when the declared form
changes.

=head1 EXAMPLES

A failing declaration reports as: not ok - cpanfile
declares Net::Cmd at 3.17, with the parsed value shown as
undefined while the bare libnet declaration stands.

=head1 EXPECTED STATE

No bare libnet prerequisite anywhere in the floor set;
Net::Cmd declared at 3.17 in cpanfile, Makefile.PL and
dist.ini; the Plack, Dancer2, JSON::XS, Starman and perl
floors unchanged and agreed across the three files; the
dist.ini AutoPrereqs section skipping R483ExtraModule, and
no source carrier declaring that name.

=cut
