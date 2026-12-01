use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::AppConfiguration::ConfigurationSettingPage
    :isa(Azure::SDK::Core::Page) {
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::ConfigurationSettingPage - one key-value page

=head1 DESCRIPTION

Extends L<Azure::SDK::Core::Page>. Its continuation token is the opaque relative
next link returned by App Configuration. C<items> contains
L<Azure::SDK::AppConfiguration::ConfigurationSetting> objects. Inherited
C<items>, C<continuation_token>, C<has_more>, and C<count> methods provide page
access.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>, L<Azure::SDK::Core::Pager>

=cut