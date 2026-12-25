##----------------------------------------------------------------------------
## HTML Object - ~/lib/HTML/Object/DOM/Element/SelectedContent.pm
## Version v0.1.0
## Copyright(c) 2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2026/12/23
## Modified 2026/12/23
## All rights reserved
## 
## 
## This program is free software; you can redistribute  it  and/or  modify  it
## under the same terms as Perl itself.
##----------------------------------------------------------------------------
package HTML::Object::DOM::Element::SelectedContent;
BEGIN
{
    use strict;
    use warnings;
    warnings::register_categories( 'HTML::Object' );
    use parent qw( HTML::Object::DOM::Element );
    our $VERSION = 'v0.1.0';
};

use strict;
use warnings;

sub init
{
    my $self = shift( @_ );
    $self->{_init_strict_use_sub} = 1;
    $self->SUPER::init( @_ ) || return( $self->pass_error );
    $self->{tag} = 'selectedcontent' if( !CORE::length( "$self->{tag}" ) );
    return( $self );
}

1;
# NOTE POD
__END__

=encoding utf-8

=head1 NAME

HTML::Object::DOM::Element::SelectedContent - HTML Object DOM SelectedContent Class

=head1 SYNOPSIS

    use HTML::Object::DOM::Element::SelectedContent;
    my $selectedcontent = HTML::Object::DOM::Element::SelectedContent->new || 
        die( HTML::Object::DOM::Element::SelectedContent->error );

=head1 VERSION

    v0.1.0

=head1 DESCRIPTION

This interface represents a &lt;selectedcontent&gt; element in the DOM.

=head1 PROPERTIES

Inherits properties from its parent L<HTML::Object::DOM::Element>

=head1 METHODS

Inherits methods from its parent L<HTML::Object::DOM::Element>

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 SEE ALSO

L<Mozila documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLSelectedContentElement>, L<Mozilla documentation on selectedcontent element|https://developer.mozilla.org/en-US/docs/Web/HTML/Element/selectedcontent>

=head1 COPYRIGHT & LICENSE

Copyright(c) 2026 DEGUEST Pte. Ltd.

All rights reserved

This program is free software; you can redistribute it and/or modify it under the same terms as Perl itself.

=cut

