##----------------------------------------------------------------------------
## HTML Object - ~/lib/HTML/Object/DOM/Element/GeoLocation.pm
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
package HTML::Object::DOM::Element::GeoLocation;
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
    $self->{tag} = 'geolocation' if( !CORE::length( "$self->{tag}" ) );
    return( $self );
}

# Note: property autolocate
sub autolocate : lvalue { return( shift->_set_get_property( { attribute => 'autolocate', is_boolean => 1, callback => sub { return( $_[0]->hasAttribute( $_[1] ) ? 1 : 0 ); } }, @_ ) ); }

# Note: error is inherited from the parent class.

# Note: deprecated property initialPermissionStatus read-only
sub initialPermissionStatus { return; }

# Note: property invalidReason read-only
# A browser-dependent read-only property requires a native implementation.
sub invalidReason { return; }

# Note: property isValid read-only
# A browser-dependent read-only property requires a native implementation.
sub isValid { return; }

sub onlocation : lvalue { return( shift->on( 'location', @_ ) ); }

sub onpromptaction : lvalue { return( shift->on( 'promptaction', @_ ) ); }

sub onpromptdismiss : lvalue { return( shift->on( 'promptdismiss', @_ ) ); }

sub onvalidationstatuschange : lvalue { return( shift->on( 'validationstatuschange', @_ ) ); }

# Note: property permissionStatus read-only
# A browser-dependent read-only property requires a native implementation.
sub permissionStatus { return; }

# Note: property position read-only
# A browser-dependent read-only property requires a native implementation.
sub position { return; }

# Note: property watch
sub watch : lvalue { return( shift->_set_get_property( { attribute => 'watch', is_boolean => 1, callback => sub { return( $_[0]->hasAttribute( $_[1] ) ? 1 : 0 ); } }, @_ ) ); }

1;
# NOTE POD
__END__

=encoding utf-8

=head1 NAME

HTML::Object::DOM::Element::GeoLocation - HTML Object DOM GeoLocation Class

=head1 SYNOPSIS

    use HTML::Object::DOM::Element::GeoLocation;
    my $geolocation = HTML::Object::DOM::Element::GeoLocation->new || 
        die( HTML::Object::DOM::Element::GeoLocation->error );

=head1 VERSION

    v0.1.0

=head1 DESCRIPTION

The HTMLGeolocationElement interface of the HTML DOM API represents the &lt;geolocation&gt; element, and provides access to its properties and events.

=head1 PROPERTIES

Inherits properties from its parent L<HTML::Object::DOM::Element>

=head2 autolocate

A boolean value indicating whether the browser should immediately request location data when the C<geolocation> element is rendered, provided permission is previously granted. Reflects the value of the C<geolocation> autolocate attribute.

Example:

    <geolocation autolocate></geolocation>

    my $geo = $doc->querySelector("geolocation");
    say($geo->autolocate); # true

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/autolocate>

=head2 error

The inherited C<error()> method retains its Perl error-handling semantics. The browser property is not implemented.

=head2 invalidReason

Read-only.

An enumerated value representing the reason why the C<install> element is invalid.

Example:

    <geolocation></geolocation>
    <geolocation></geolocation>
    <geolocation></geolocation>
    <geolocation></geolocation>

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/invalidReason>

=head2 isValid

Read-only.

A boolean value indicating whether the C<geolocation> element is valid or invalid.

Example:

    <geolocation></geolocation>

    my $geo = $doc->querySelector("geolocation");
    say($geo->isValid);
    # true, provided the `<geolocation>` element is valid

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/isValid>

=head2 permissionStatus

Read-only.

A string representing the current permission status for the geolocation feature.

Example:

    <geolocation></geolocation>

    my $geo = $doc->querySelector("geolocation");
    say($geo->permissionStatus);
    # "prompt" if this is the first time the user has accessed this page

Another example:

    geo->addEventListener("promptaction", notifyUserGrantPermission);

Another example:

    sub notifyUserGrantPermission() {
        if (geo->permissionStatus == "denied" || geo->permissionStatus == "prompt") {
            statusElem->textContent =
                'Please press the "Use location" button again and allow location for this site.';
        }
    }

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/permissionStatus>

=head2 position

Read-only.

A C<GeolocationPosition> object representing the user's position, in the event of successful location data retrieval.

Example:

    <geolocation autolocate></geolocation>

    my $geo = $doc->querySelector("geolocation");
    $geo->addEventListener("location", () => {
        if ($geo->position) {
            say(
                `(${$geo->position->coords->latitude},${$geo->position->coords->longitude})`,
            );
        } elsif ($geo->error) {
            say($geo->error->message);
        }
    });

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/position>

=head2 watch

A boolean value indicating whether the browser should continuously update the user's location data whenever the position of their device changes, or only retrieve it once. Reflects the value of the C<geolocation> watch attribute.

Example:

    <geolocation watch></geolocation>

    my $geo = $doc->querySelector("geolocation");
    say($geo->watch); # true

Another example:

    <geolocation watch></geolocation>
    <p id="output"></p>

Another example:

    my $outputElem = $doc->querySelector("#output");
    my $geo = $doc->querySelector("geolocation");
    say($geo->watch); # true

Another example:

    geo->addEventListener("location", () => {
        if (geo->position) {
            outputElem->textContent += `(${geo->position->coords->latitude},${geo->position->coords->longitude}), `;
        } elsif (geo->error) {
            outputElem->textContent += `${geo->error->message}, `;
        }
    });

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/watch>

=head1 METHODS

Inherits methods from its parent L<HTML::Object::DOM::Element>

=head1 EVENTS

Event listeners for those events can also be found by prepending C<on> before the event type:

For example, C<location> event listeners can be set also with C<onlocation> method:

    $e->onlocation(sub{ # do something });
    # or as an lvalue method
    $e->onlocation = sub{ # do something };

=head2 location

Fired whenever the browser receives location data, or error information when the location data request was unsuccessful.

Example:

    addEventListener("location", (event) => { })

    onlocation = (event) => { }

Another example:

    geo->addEventListener("location", () => {
        if (geo->position) {
            say(
                `${geo->position->coords->latitude},${geo->position->coords->longitude}`,
            );
            drawMap(geo->position->coords->latitude, geo->position->coords->longitude, geo);
        } elsif (geo->error) {
            say(geo->error->message);
        }
    });

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/location_event>

=head2 promptaction

Fired whenever the user activates the C<geolocation> element and selects an option from the resulting dialog, either to grant or deny geolocation permission.

Example:

    addEventListener("promptaction", (event) => { })

    onpromptaction = (event) => { }

Another example:

    geo->addEventListener("promptaction", notifyUserGrantPermission);

Another example:

    sub notifyUserGrantPermission() {
        if (geo->permissionStatus == "denied" || geo->permissionStatus == "prompt") {
            statusElem->textContent =
                'Please press the "Use location" button again and allow location for this site.';
        }
    }

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/promptaction_event>

=head2 promptdismiss

Fired whenever the user activates the C<geolocation> element and dismisses the resulting dialog, by pressing the "close" button or the Esc key.

Example:

    addEventListener("promptdismiss", (event) => { })

    onpromptdismiss = (event) => { }

Another example:

    geo->addEventListener("promptdismiss", notifyUserRetrySelection);

Another example:

    sub notifyUserRetrySelection() {
        statusElem->textContent =
            'Please press the "Use location" button again and allow location for this site.';
    }

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/promptdismiss_event>

=head2 validationstatuschange

Fired whenever the C<geolocation> element's validation status changes. This change is reflected in a change to the invalidReason property and, if the element has become valid or invalid, also in a change to the isValid property.

Example:

    addEventListener("validationstatuschange", (event) => { })

    onvalidationstatuschange = (event) => { }

Another example:

    geo->addEventListener("validationstatuschange", () => {
        if (geo->isValid) {
            reasonElem->textContent = `<geolocation> is valid`;
        } else {
            reasonElem->textContent = `Invalid reason: ${geo->invalidReason}`;
        }
    });

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/validationstatuschange_event>

=head1 DEPRECATED PROPERTIES

=head2 initialPermissionStatus

Read-only.

An enumerated value representing the permission status for the geolocation feature when the page first loads.

Example:

    <geolocation></geolocation>

    my $geo = $doc->querySelector("geolocation");
    say($geo->initialPermissionStatus);
    # "granted" if the user previously granted permission before reloading the page

Another example:

    <geolocation>
        Your browser doesn't support the <code>&lt;geolocation&gt;</code> element.
    </geolocation>
    <p id="status"></p>
    <p id="output"></p>

Another example:

    my $statusElem = $doc->querySelector("#status");
    my $outputElem = $doc->querySelector("#output");
    my $geo = $doc->querySelector("geolocation");

Another example:

    if (geo->initialPermissionStatus == "prompt") {
        statusElem->textContent =
            "Please press the button to allow access to your location data and start requesting it.";
    } elsif (geo->initialPermissionStatus == "denied") {
        statusElem->textContent =
            "Permission previously denied. Please press the button to allow access to your location data and start requesting it.";
    } elsif (geo->initialPermissionStatus == "granted") {
        statusElem->textContent =
            "Permission previously granted. Please press the button to start requesting location data.";
    }

Another example:

    geo->addEventListener("location", () => {
        statusElem->textContent = "Data requested";
        if (geo->position) {
            outputElem->textContent += `(${geo->position->coords->latitude},${geo->position->coords->longitude}), `;
        } elsif (geo->error) {
            outputElem->textContent += `${geo->error->message}, `;
        }
    });

See also L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement/initialPermissionStatus>

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 SEE ALSO

L<Mozila documentation|https://developer.mozilla.org/en-US/docs/Web/API/HTMLGeolocationElement>, L<Mozilla documentation on geolocation element|https://developer.mozilla.org/en-US/docs/Web/HTML/Element/geolocation>

=head1 COPYRIGHT & LICENSE

Copyright(c) 2026 DEGUEST Pte. Ltd.

All rights reserved

This program is free software; you can redistribute it and/or modify it under the same terms as Perl itself.

=cut

