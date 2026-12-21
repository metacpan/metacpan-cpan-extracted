package App::perlc::LibPath;

use strict;
use warnings;

use App::perlc::Util qw(
    lazy_confess
    lazy_realpath
);

# Lib dir being checked, for build and runtime alike: the build sets it from
# the options, the generated script from its header.  given_lib_path: as given
# or found, untouched, for messages.  lib_path: its real path, for all else.
# Functions, called by full name, as App::perlc and others have lib_path
# methods of their own.

{
    my $given_lib_path;
    my $lib_path;

    # lib_path: worked out from given_lib_path unless passed, as the generated
    # script does, having the build's, not its cwd
    sub set_lib_path {
        my (%args) = @_;

        my $given_lib_path_arg = delete $args{given_lib_path};
        my $lib_path_arg       = delete $args{lib_path};

        lazy_confess("Unrecognized parameters: @{[ keys %args ]}") if keys %args;

        $given_lib_path = $given_lib_path_arg;

        $lib_path
            = defined $lib_path_arg       ? $lib_path_arg
            : defined $given_lib_path_arg ? lazy_realpath($given_lib_path_arg)
            :                               undef;

        return;
    }

    sub given_lib_path {
        return $given_lib_path // lazy_confess('App::perlc::LibPath given_lib_path is read before it is set');
    }

    sub lib_path {
        return $lib_path // lazy_confess('App::perlc::LibPath lib_path is read before it is set');
    }
}

1;
