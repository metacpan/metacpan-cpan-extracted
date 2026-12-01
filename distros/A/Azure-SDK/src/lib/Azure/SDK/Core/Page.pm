use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Page {
    use Carp qw(croak);

    field $items              :param :reader = undef;
    field $continuation_token :param :reader = undef;

    ADJUST {
        $items //= [];
        croak 'Azure::SDK::Core::Page items must be an array reference'
            unless ref $items eq 'ARRAY';

        # Every Azure list API signals "last page" with an empty token rather
        # than by omitting it. Normalizing to undef here means callers test one
        # condition instead of two, and subclasses inherit that guarantee.
        $continuation_token = undef
            if defined $continuation_token && !length $continuation_token;
    }

    method has_more () {
        return defined $continuation_token ? 1 : 0;
    }

    method count () {
        return scalar @{$items};
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Page - one page of a list operation

=head1 SYNOPSIS

  my $page = Azure::SDK::Core::Page->new(
      items              => \@results,
      continuation_token => $token,
  );

  while ( $page->has_more ) {
      $page = $fetch->( $page->continuation_token );
  }

=head1 DESCRIPTION

The service-agnostic half of a paged response: the items on this page and the
token needed to request the next one. Service libraries subclass this to add
whatever metadata their list API echoes back, as
L<Azure::SDK::Storage::Blobs::BlobPage> does with the container name and prefix.

This lives in Core rather than in a service library because every comparison SDK
treats paging as a core concept: .NET has C<Page<T>> and C<Pageable<T>> in
Azure.Core, Python has C<ItemPaged> in azure-core, and Rust has C<Pager<T>> in
azure_core. Keeping it here means the second service to add a list operation
inherits the behavior instead of restating it.

=head2 Continuation tokens

Tokens are opaque and must be round-tripped exactly as received. Do not parse,
truncate, or infer meaning from them; the format differs between Azure and the
emulators, and between services.

=head1 CONSTRUCTOR

=head2 new

Named parameters: C<items> (array reference, defaults to empty) and
C<continuation_token>. An empty-string token is normalized to C<undef>.

=head1 METHODS

=head2 items

The array reference of items on this page.

=head2 continuation_token

The opaque token for the next page, or C<undef> on the last page.

=head2 has_more

True when another page is available.

=head2 count

The number of items on this page.

=head1 SEE ALSO

L<Azure::SDK::Storage::Blobs::BlobPage>

=cut
