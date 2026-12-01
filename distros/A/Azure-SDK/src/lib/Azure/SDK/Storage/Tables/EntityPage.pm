use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::Storage::Tables::EntityPage :isa(Azure::SDK::Core::Page) {
    field $next_partition_key :param :reader = undef;
    field $next_row_key       :param :reader = undef;
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::EntityPage - one page from Query Entities

=head1 DESCRIPTION

Extends L<Azure::SDK::Core::Page> with the two opaque continuation header values
returned by Table Storage.

=cut