package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use Cwd        qw(abs_path getcwd);
use File::Temp qw(tempdir);
use JSON::PP   qw(decode_json);

# Given the unpacked dist and an explicit library but no Alien, when make test
# runs, then all native tests still pass.
sub check_explicit_library {
    my ( $native, $src, $tmp, $tar ) = @_;
    my $here = getcwd();
    subtest 'explicit library without Alien in the unpacked dist' => sub {
        plan( skip_all => 'native library variable required' ) if !defined $native || !-f $native;
        plan( skip_all => 'no tarball' )                       if @{$tar} != 1;

        # Repository replay data is not part of the standalone distribution.
        local $ENV{RICEMATH_DIAMOND_RESULTS} = undef;
        local $ENV{RICEMATH_DIAMOND_LIB}     = $native;
        local $ENV{PERL5OPT}                 = "-I$src/t/lib -MWithoutAlien";
        my ($dist) = glob "$tmp/unpacked/*";
        chdir $dist or croak "chdir: $!";
        is( system( $^X, '-e', 'exit eval { require Alien::RiceMath; 1 } ? 1 : 0' ),
            0, 'Alien::RiceMath cannot be loaded in the test environment' );
        is( system( $^X,    'Makefile.PL' ), 0, 'Makefile.PL works without Alien' );
        is( system( 'make', 'test' ), 0,
            'make test passes with the library variable and no Alien' );
        chdir $here or croak "chdir: $!";
    };
    return;
}

sub check_without_library {
    my ( $tmp, $tar ) = @_;
    my $here = getcwd();

    # Given no library variable, when make test runs in the unpacked tarball, then it
    # passes and prints why the native tests are skipped.
SKIP: {
        skip( 'no tarball', 3 ) if @{$tar} != 1;
        local %ENV = %ENV;
        delete @ENV{qw(RICEMATH_DIAMOND_LIB LD_LIBRARY_PATH DYLD_LIBRARY_PATH)};
        my $out = "$tmp/unpacked";
        mkdir $out                                        or croak "mkdir: $!";
        system( 'tar', '-xzf', @{$tar}, '-C', $out ) == 0 or croak 'tar failed';
        my ($dist) = glob "$out/*";
        chdir $dist or croak "chdir: $!";
        is( system("'$^X' Makefile.PL >'$tmp/log' 2>&1"), 0, 'Makefile.PL works in the tarball' );
        open my $run, '-|', 'make test 2>&1' or croak "make: $!";
        my $text   = do { local $/ = undef; <$run> };
        my $status = close($run) ? 0 : 1;
        my $found  = system( $^X, '-Ilib', '-MMath::RiceMath::Diamond::FFI',
            '-e', 'exit !eval { Math::RiceMath::Diamond::FFI::find_library(); 1 }' ) == 0;
        chdir $here                                         or croak "chdir: $!";
        is( $status, 0, 'make test passes in the tarball' ) or diag($text);
        skip( 'a native library is installed on this machine', 1 ) if $found;
        like(
            $text,
            qr/skipped:[^\n]*RICEMATH_DIAMOND_LIB[^\n]*releases/x,
            'the skip names the variable and the download page'
        );
    }

    return;
}

sub check_dist {

    # Tests run from the repository root (prove -I perl/lib -r perl/t).
    my $root = -d 'perl' ? 'perl' : q{.};
    plan( skip_all => 'repository checkout required' )
        if !-d 'perl' || ( !-d '.git' && !-f '.git' );

    my $have_make = system('make --version >/dev/null 2>&1') == 0;
    skip_all('make is not installed') if !$have_make;

    my $tmp = tempdir( CLEANUP => 1 );
    my $src = "$tmp/perl";
    my $rc  = system( 'cp', '-R', $root, $src );
    is( $rc, 0, 'copy of perl/ outside the tree' );

    my $native = $ENV{RICEMATH_DIAMOND_LIB};
    $native = abs_path($native) if defined $native && -f $native;
    my $here = getcwd();
    chdir $src or croak "chdir: $!";
    my $ok = 1;
    for my $cmd ( [ $^X, 'Makefile.PL' ], [ 'make', 'distcheck' ], [ 'make', 'dist' ] ) {
        $rc = system( join q{ }, @{$cmd}, '>', "$tmp/log", '2>&1' );
        is( $rc, 0, "@{$cmd} works" ) or $ok = 0;
        last if !$ok;
    }
    subtest 'runtime prerequisite metadata' => sub {
        plan( skip_all => 'metadata generation failed' ) if !$ok;

        # Given generated metadata, when read, then Alien is a runtime prerequisite.
        open my $meta, '<', 'MYMETA.json' or croak "MYMETA.json: $!";
        my $metadata = decode_json( do { local $/ = undef; <$meta> } );
        close $meta or croak "MYMETA.json: $!";
        ok( exists $metadata->{prereqs}{runtime}{requires}{'Alien::RiceMath'},
            'Alien::RiceMath is a runtime prerequisite' );
    };
    chdir $here or croak "chdir: $!";
    my @tar = glob "$src/*.tar.gz";
    is( scalar @tar,               1, 'make dist made one tarball' );
    is( [ map {s{.*/}{}rx} @tar ], ['Math-RiceMath-Diamond-v0.2.0.tar.gz'], 'tarball name' );

    check_without_library( $tmp, \@tar );

    check_explicit_library( $native, $src, $tmp, \@tar );

    return;
}

# Given the LICENSE file of the distribution, when read, then it has the full
# text of the Apache License 2.0 and the full text of the MIT licence.
sub check_licence_text {
    my $file = 'perl/LICENSE';
    open my $fh, '<', $file or croak "$file: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "$file: $!";
    my @lines      = split /\n/x, $text;
    my $apache     = 'TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION';
    my $mit        = 'Permission is hereby granted, free of charge,';
    my $has_apache = grep { $_ eq $apache } @lines;
    my $has_mit    = grep { index( $_, $mit ) == 0 } @lines;
    ok( $has_apache, 'LICENSE has the full Apache License 2.0 text' );
    ok( $has_mit,    'LICENSE has the full MIT licence text' );
    return;
}

# Only the repository checkout has perl/LICENSE at this path; the unpacked dist does not.
check_licence_text() if -f 'perl/LICENSE';
check_dist();

done_testing;
1;
