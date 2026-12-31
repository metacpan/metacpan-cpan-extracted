use strict;
use warnings;

# Which walk dig and dig_m are: the one in Data::Dig::XS, when it is installed,
# or Data::Dig's own (#109). It is chosen once, as Data::Dig loads, so each
# case runs in a perl of its own. Local::StandInXS stands in for Data::Dig::XS

use Test::More tests => 4;

use Carp qw(confess);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin ();

my $temp_dir = tempdir( CLEANUP => 1 );

subtest 'Data::Dig->backend says which walk is in use' => sub {
    my @cases = (
        {   data_dig_xs      => 'missing',
            forced_backend   => undef,
            expected_backend => 'PP',
            why              => 'it is optional',
        },
        {   data_dig_xs      => 'installed',
            forced_backend   => undef,
            expected_backend => 'XS',
            why              => 'used without being asked for',
        },
        {   data_dig_xs      => 'broken',
            forced_backend   => undef,
            expected_backend => 'PP',
            why              => 'one that dies as it loads is not used',
        },
        {   data_dig_xs      => 'other_handover',
            forced_backend   => undef,
            expected_backend => 'PP',
            why              => 'one for another Data::Dig is not used',
        },
        {   data_dig_xs      => 'installed',
            forced_backend   => 'PP',
            expected_backend => 'PP',
            why              => 'PP turns it off',
        },
        {   data_dig_xs      => 'installed',
            forced_backend   => 'XS',
            expected_backend => 'XS',
            why              => 'XS asks for it',
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $data_dig_xs      = delete $case->{data_dig_xs};
        my $forced_backend   = delete $case->{forced_backend};
        my $expected_backend = delete $case->{expected_backend};
        my $why              = delete $case->{why};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $output = run_perl(
            data_dig_xs    => $data_dig_xs,
            forced_backend => $forced_backend,
            code           => <<'END_CODE',
use Data::Dig qw(dig dig_m);

my $city = dig( { customer => { city => 'Oakland' } }, qw(customer city) );
my $item = dig_m( [ ['lamp'] ], 0, 0 );

print Data::Dig->backend, ": $city, $item, ", Local::StandInXS->steps_taken, " steps\n";
END_CODE
        );

        # The stand-in takes every step but the last, so one in each call
        my $expected_steps_taken = $expected_backend eq 'XS' ? 2 : 0;
        my $expected_output      = "$expected_backend: Oakland, lamp, $expected_steps_taken steps\n";

        my $test_name = format_setting( $data_dig_xs, $forced_backend ) . " uses $expected_backend: $why";
        is( $output, $expected_output, $test_name );
    }
};

subtest 'use Data::Dig throws' => sub {
    my $forced      = 'PERL_DATA_DIG_BACKEND is XS, but';
    my $cannot_load = "$forced Data::Dig::XS can't be loaded:";

    my $is_windows = $^O eq 'MSWin32';    ## no critic (ProhibitPunctuationVars) $^O is the usual way to name the platform

    my @cases = (
        {   data_dig_xs        => 'missing',
            forced_backend     => 'XS',
            expected_exception => qr/\A \Q$cannot_load\E [ ] Can't [ ] locate/x,
            why                => 'XS never falls back',
        },
        {   data_dig_xs        => 'broken',
            forced_backend     => 'XS',
            expected_exception => qr/\A \Q$cannot_load\E [ ] built [ ] for [ ] another [ ] Perl \n/x,
            why                => 'XS says why it does not load',
        },
        {   data_dig_xs        => 'other_handover',
            forced_backend     => 'XS',
            expected_exception => qr/\A \Q$forced\E [ ] Data::Dig::XS [ ] doesn't [ ] work [ ] with [ ] Data::Dig [ ]/x,
            why                => 'XS says why it is not used',
        },
        {   data_dig_xs        => 'installed',
            forced_backend     => 'xs',
            expected_exception => qr/\A PERL_DATA_DIG_BACKEND [ ] is [ ] 'xs', [ ] not [ ] PP [ ] or [ ] XS \n/x,
            why                => 'the case matters',
        },
        {   data_dig_xs        => 'installed',
            forced_backend     => '',
            expected_exception => qr/\A PERL_DATA_DIG_BACKEND [ ] is [ ] '', [ ] not [ ] PP [ ] or [ ] XS \n/x,
            why                => 'empty is not unset',
            skip_reason        => $is_windows ? 'on Windows, setting a variable to an empty string unsets it' : undef,
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $data_dig_xs        = delete $case->{data_dig_xs};
        my $forced_backend     = delete $case->{forced_backend};
        my $expected_exception = delete $case->{expected_exception};
        my $why                = delete $case->{why};
        my $skip_reason        = delete $case->{skip_reason};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $test_name = format_setting( $data_dig_xs, $forced_backend ) . " dies: $why";

    SKIP: {
            skip "$test_name: $skip_reason", 1 if defined $skip_reason;

            my $output = run_perl(
                data_dig_xs    => $data_dig_xs,
                forced_backend => $forced_backend,
                code           => qq{use Data::Dig;\nprint "loaded\\n";\n},
            );

            like( $output, $expected_exception, $test_name );
        }
    }
};

subtest 'a Data::Dig::XS that does not load goes unseen' => sub {
    my @cases = (    #
        { data_dig_xs => 'missing' },
        { data_dig_xs => 'broken' },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $data_dig_xs = $case->{data_dig_xs};

        # Exporter::Tiny loads first, as it may try modules of its own
        my $output = run_perl(
            data_dig_xs    => $data_dig_xs,
            forced_backend => undef,
            code           => <<'END_CODE',
use Exporter::Tiny ();

my @handled;
$SIG{__DIE__} = sub { push @handled, @_ };

require Data::Dig;

print Data::Dig->backend, ": \$\@ is '$@', and __DIE__ handled '@handled'\n";
END_CODE
        );

        my $test_name = format_setting( $data_dig_xs, undef ) . q{ leaves nothing in $@, and calls no __DIE__ handler};
        is( $output, "PP: \$\@ is '', and __DIE__ handled ''\n", $test_name );
    }
};

subtest 'PERL_DATA_DIG_BACKEND is read once, as Data::Dig loads' => sub {
    my @cases = (
        {   forced_backend   => undef,
            changed_backend  => 'PP',
            expected_backend => 'XS',
        },
        {   forced_backend   => 'PP',
            changed_backend  => 'XS',
            expected_backend => 'PP',
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $forced_backend   = delete $case->{forced_backend};
        my $changed_backend  = delete $case->{changed_backend};
        my $expected_backend = delete $case->{expected_backend};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $output = run_perl(
            data_dig_xs    => 'installed',
            forced_backend => $forced_backend,
            code           => <<"END_CODE",
use Data::Dig qw(dig);

\$ENV{PERL_DATA_DIG_BACKEND} = '$changed_backend';

my \$city = dig( { customer => { city => 'Oakland' } }, qw(customer city) );

print Data::Dig->backend, ": \$city, ", Local::StandInXS->steps_taken, " steps\\n";
END_CODE
        );

        # The stand-in takes every step but the last
        my $expected_steps_taken = $expected_backend eq 'XS' ? 1 : 0;
        my $expected_output      = "$expected_backend: Oakland, $expected_steps_taken steps\n";

        my $test_name = format_setting( 'installed', $forced_backend )
            . " still uses $expected_backend after the variable is changed to $changed_backend";
        is( $output, $expected_output, $test_name );
    }
};

# What code prints, to stdout and stderr, in a new perl with this one's @INC
sub run_perl {
    my %args = @_;

    my $data_dig_xs    = delete $args{data_dig_xs};
    my $forced_backend = delete $args{forced_backend};
    my $code           = delete $args{code};

    confess 'data_dig_xs is required'                    if !defined $data_dig_xs;
    confess 'code is required'                           if !defined $code;
    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $script = File::Spec->catfile( $temp_dir, 'case.pl' );

    open my $script_fh, '>', $script or die "Can't write $script: $!";
    print {$script_fh} "use strict;\nuse warnings;\nuse Local::StandInXS '$data_dig_xs';\n$code";
    close $script_fh or die "Can't write $script: $!";

    my @include_options = map {"-I$_"} "$FindBin::Bin/lib", grep { !ref } @INC;
    my $command         = join ' ', map {qq{"$_"}} $^X, @include_options, $script;

    my %env = %ENV;

    if ( defined $forced_backend ) {
        $env{PERL_DATA_DIG_BACKEND} = $forced_backend;
    } else {
        delete $env{PERL_DATA_DIG_BACKEND};
    }

    local %ENV = %env;

    my $output = qx{$command 2>&1};    ## no critic (ProhibitBacktickOperators) core only, and works on Windows

    return $output;
}

sub format_setting {
    my ( $data_dig_xs, $forced_backend ) = @_;

    my $formatted_backend = defined $forced_backend ? "PERL_DATA_DIG_BACKEND='$forced_backend'" : 'PERL_DATA_DIG_BACKEND unset';
    my $formatted_setting = "$formatted_backend, Data::Dig::XS $data_dig_xs,";

    return $formatted_setting;
}
