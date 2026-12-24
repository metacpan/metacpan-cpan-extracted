package App::perlc::LibPath;

use strict;
use warnings;

use App::perlc::Util qw(
    lazy_confess
);

# Lib dir being checked, for build and runtime alike: the build sets it from
# the options, the generated script from its header.  given_lib_path: as given
# or found, untouched, for messages.  lib_path: its real path, resolved by the
# build, for all else.  Functions, called by full name, as App::perlc and
# others have lib_path methods of their own.

{
    my $given_lib_path;
    my $lib_path;

    # Both undef to unset
    sub set_lib_path {
        my (%args) = @_;

        $given_lib_path = delete $args{given_lib_path};
        $lib_path       = delete $args{lib_path};

        lazy_confess("Unrecognized parameters: @{[ keys %args ]}") if keys %args;

        return;
    }

    sub given_lib_path {
        return $given_lib_path || lazy_confess('App::perlc::LibPath given_lib_path is read before it is set');
    }

    sub lib_path {
        return $lib_path || lazy_confess('App::perlc::LibPath lib_path is read before it is set');
    }
}

1;
