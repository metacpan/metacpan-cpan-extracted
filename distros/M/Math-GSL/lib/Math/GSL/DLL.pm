package Math::GSL::DLL;
use strict;
use warnings;

# Windows has no rpath, so it must be told where the DLLs are if GSL was
# built by Math::GSL::Alien. The list is empty for a system GSL.
if ( $^O eq 'MSWin32' ) {
    require Math::GSL::Alien;
    $ENV{PATH} = join ';', Math::GSL::Alien->rpath, $ENV{PATH};
}

1;

__END__

=encoding utf8

=head1 NAME

Math::GSL::DLL - Find the GSL library on Windows

=head1 DESCRIPTION

Used by the other Math::GSL modules before they load GSL. It does nothing on
other systems.

=cut
