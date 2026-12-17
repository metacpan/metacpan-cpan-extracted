##----------------------------------------------------------------------------
## Asynchronous HTTP Request and Promise - ~/lib/HTTP/Promise/Loader.pm
## Version v0.8.0
## Copyright(c) 2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2026/12/15
## Modified 2026/12/15
## All rights reserved.
## 
## This program is free software; you can redistribute  it  and/or  modify  it
## under the same terms as Perl itself.
##----------------------------------------------------------------------------
package HTTP::Promise::Loader;
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    warnings::register_categories( 'HTTP::Promise' );
    our $VERSION = 'v0.8.0';
};

use strict;
use warnings;

# Keep the bootstrap independent of the HTTP client and its submodules.
# Only an absent shared object is an automatic fallback. Other loading errors
# indicate a broken installation and must not be concealed.
{
    no warnings 'once';
    $HTTP::Promise::IsPurePerl = 1;
    unless( $ENV{PERL_HTTP_PROMISE_PP} )
    {
        local $@;
        my $loaded = eval
        {
            require XSLoader;
            XSLoader::load( 'HTTP::Promise', $HTTP::Promise::Loader::VERSION );
            1;
        };
        if( $loaded )
        {
            $HTTP::Promise::IsPurePerl = 0;
        }
        elsif( $@ !~ /Can't locate loadable object for module HTTP::Promise in \@INC/ )
        {
            die( $@ );
        }
    }
}

1;
# NOTE: POD
__END__

=head1 NAME

HTTP::Promise::Loader - Internal native implementation bootstrap

=head1 VERSION

    v0.8.0

=head1 DESCRIPTION

This private module loads the shared C<HTTP::Promise> XS library once, without loading the HTTP client. It sets C<$HTTP::Promise::IsPurePerl> to indicate whether the distribution's native implementation is unavailable or explicitly disabled.

The version must match that of C<HTTP::Promise>.

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2021 DEGUEST Pte. Ltd.

You can use, copy, modify and redistribute this package and associated files under the same terms as Perl itself.

=cut
