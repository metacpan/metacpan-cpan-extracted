package Local::StandInXS;

# Stands in for Data::Dig::XS, in Perl, whether or not the real one is
# installed. Load it before Data::Dig, saying what Data::Dig is to find:
#
#     use Local::StandInXS 'installed';
#     use Local::StandInXS 'missing';
#     use Local::StandInXS 'broken';            # dies as it loads
#     use Local::StandInXS 'other_handover';    # for another Data::Dig
#
# Like the real one, it takes ordinary steps, a method the object has, a hash
# key or an array index, and hands the rest of the walk to Data::Dig from the
# first step that is anything else

use strict;
use warnings;

use Carp qw(confess);
use Scalar::Util qw(blessed);

# What requiring Data::Dig::XS runs
my %SOURCE_FOR = (
    installed      => 'Local::StandInXS->provide( handover_version => 1 ); 1;',
    other_handover => 'Local::StandInXS->provide( handover_version => 0 ); 1;',
    broken         => qq{die "built for another Perl\\n";},
    missing        => undef,
);

sub import {
    my ( $class, $state ) = @_;

    confess 'say what Data::Dig is to find' if !defined $state;
    confess "Unrecognized state: $state"    if !exists $SOURCE_FOR{$state};

    my $source = $SOURCE_FOR{$state};

    # First in @INC, so a Data::Dig::XS that is installed isn't found
    unshift @INC, sub {
        my ( $hook, $file ) = @_;

        return if $file ne 'Data/Dig/XS.pm';

        die "Can't locate $file\n" if !defined $source;

        open my $source_fh, '<', \$source or die "Can't open the stand-in's source: $!";

        return $source_fh;
    };

    return;
}

# Defines what Data::Dig::XS must have
sub provide {
    my ( $class, %args ) = @_;

    my $handover_version = delete $args{handover_version};

    confess 'handover_version is required'               if !defined $handover_version;
    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    no warnings 'once';

    *Data::Dig::XS::handover_version = sub { return $handover_version };
    *Data::Dig::XS::dig              = \&_dig;
    *Data::Dig::XS::dig_m            = \&_dig_m;

    return;
}

{
    my $steps_taken = 0;

    # How many steps the stand-in took itself, which shows that it ran
    sub steps_taken {
        return $steps_taken;
    }

    sub _walk {    ## no critic (RequireArgUnpacking) rebuilds @_ for the goto
        my ( $function_name, $start, @steps ) = @_;

        my $step_number = 1;

        # Every step is checked before any is taken, and an undef or a
        # reference is Data::Dig's to refuse. So is the last step, always, as
        # it runs in the caller's context
        my @bad_steps = grep { !defined || ref } @steps;

        if ( !@bad_steps ) {
            while ( @steps > 1 && _is_ordinary_step( $function_name, $start, $steps[0] ) ) {
                my $step_value = shift @steps;

                $start
                    = blessed $start        ? $start->$step_value
                    : ref $start eq 'ARRAY' ? $start->[$step_value]
                    :                         $start->{$step_value};

                $step_number++;
                $steps_taken++;
            }
        }

        # By goto, as an XSUB has no frame of its own in caller
        @_ = ( $function_name, $step_number, $start, @steps );
        goto &Data::Dig::_dig_generic;    ## no critic (ProtectPrivateVars) the handover
    }
}

sub _dig {    ## no critic (RequireArgUnpacking) hands @_ on to _walk
    unshift @_, 'dig';
    goto &_walk;
}

sub _dig_m {    ## no critic (RequireArgUnpacking) hands @_ on to _walk
    unshift @_, 'dig_m';
    goto &_walk;
}

sub _is_ordinary_step {
    my ( $function_name, $start, $step_value ) = @_;

    my $is_dig   = $function_name eq 'dig';
    my $is_index = $step_value =~ /\A-?[0-9]+\z/;

    my $is_ordinary_step
        = blessed $start        ? ( $is_dig || !$is_index ) && $start->can($step_value)
        : ref $start eq 'ARRAY' ? $is_index
        : ref $start eq 'HASH'  ? $is_dig
        :                         0;

    return $is_ordinary_step;
}

1;
