package PXDE::Service;
use v5.36;
our $VERSION = '0.001';
1;
__END__

=head1 NAME

PXDE::Service - Shared desktop services for PXDE

=head1 DESCRIPTION

PXDE::Service is a local service for the PXDE desktop. It lets desktop
programs share work instead of doing the same work every time they start.

This first version provides a private
local socket, an asynchronous client and event subscriptions. It also keeps a shared application catalog and watches desktop files.
It also keeps a shared icon path cache. It can launch applications and track direct child exits. An optional isolated X11 worker provides shared desktop state and control.

See L<PXDE::Service::Client>, L<PXDE::Service::Server> and
L<PXDE::Service::Protocol>.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
