##----------------------------------------------------------------------------
## Asynchronous HTTP Request and Promise - ~/lib/HTTP/Promise/Headers/PP.pm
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
package HTTP::Promise::Headers::PP;
BEGIN
{
    use v5.16.0;
    use v5.16.0;
    use strict;
    use warnings;
    warnings::register_categories( 'HTTP::Promise' );
    our $VERSION = 'v0.8.0';
};

use strict;
use warnings;

# The public API and ordering rules are shared with the XS implementation.
# These primitives operate on the same ordinary Perl hash and array references.
sub _header_key
{
    my( $self, $name ) = @_;
    return if( !defined( $name ) );
    $name = "$name";
    return if( $name !~ /\A[!#\$%&'*+.^_`|~0-9A-Za-z-]+\z/ );
    $name =~ tr/A-Z_/a-z-/;
    return( $name );
}

sub _header_lookup
{
    my( $fields, $key ) = @_;
    return( $fields->{ $key } );
}

sub _header_store
{
    my( $fields, $key, $values ) = @_;
    if( defined( $values ) )
    {
        $fields->{ $key } = $values;
    }
    else
    {
        delete( $fields->{ $key } );
    }
    return;
}

1;
# NOTE: POD
__END__

=head1 NAME

HTTP::Promise::Headers::PP - Internal pure-Perl header primitives

=head1 VERSION

    v0.8.0

=head1 DESCRIPTION

This private module supplies the header storage primitives when the C<HTTP::Promise> XS library is unavailable or C<PERL_HTTP_PROMISE_PP> is set.

It is selected by L<HTTP::Promise::Headers> and is not a separate public class.

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2021 DEGUEST Pte. Ltd.

You can use, copy, modify and redistribute this package and associated files under the same terms as Perl itself.

=cut
