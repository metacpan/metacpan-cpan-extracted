use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::AppConfiguration::ConfigurationSnapshotPage
    :isa(Azure::SDK::Core::Page) {
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::ConfigurationSnapshotPage - one snapshot page

=head1 DESCRIPTION

Extends L<Azure::SDK::Core::Page>. C<items> contains
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot> objects and
C<continuation_token> contains the opaque relative next link returned by App
Configuration. Inherited C<has_more> and C<count> methods describe the page.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>, L<Azure::SDK::Core::Pager>

=cut