use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::Storage::Tables::TablePage :isa(Azure::SDK::Core::Page) {
    method next_table_name () {
        return $self->continuation_token;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::TablePage - one page from List Tables

=head1 DESCRIPTION

Extends L<Azure::SDK::Core::Page>. C<next_table_name> aliases the opaque
C<x-ms-continuation-NextTableName> continuation value.

=cut