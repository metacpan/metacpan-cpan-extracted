use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::Core::Pager {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $fetch_page         :param;
    field $continuation_token :param :reader = undef;

    field $current_page :reader = undef;
    field $item_index = 0;
    field $exhausted  = 0;
    field %seen_tokens;

    ADJUST {
        croak 'Azure::SDK::Core::Pager fetch_page must be a code reference'
            unless ref $fetch_page eq 'CODE';

        $continuation_token = undef
            if defined $continuation_token && !length $continuation_token;
        $seen_tokens{$continuation_token} = 1
            if defined $continuation_token;
    }

    method has_more () {
        return $exhausted ? 0 : 1;
    }

    method items () {
        return $current_page ? $current_page->items : [];
    }

    method next_page () {
        return undef if $exhausted;

        my $page = $fetch_page->($continuation_token);
        croak 'Azure::SDK::Core::Pager fetch_page must return an Azure::SDK::Core::Page'
            unless blessed($page)
            && $page->isa('Azure::SDK::Core::Page');

        $current_page = $page;
        $item_index    = 0;

        my $next_token = $page->continuation_token;
        if (defined $next_token && $seen_tokens{$next_token}++) {
            $continuation_token = $next_token;
            $exhausted = 1;
            croak 'Page listing returned a repeated continuation token';
        }

        $continuation_token = $next_token;
        $exhausted = 1 unless defined $continuation_token;

        return $page;
    }

    method next_item () {
        while (1) {
            if ($current_page && $item_index < $current_page->count) {
                return $current_page->items->[$item_index++];
            }

            return undef if $exhausted;
            $self->next_page;
        }
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Pager - lazy traversal of Azure paged operations

=head1 SYNOPSIS

  my $pager = Azure::SDK::Core::Pager->new(
      fetch_page => sub ($continuation_token) {
          return $client->list_widgets(marker => $continuation_token);
      },
  );

  while (my $item = $pager->next_item) {
      process($item);
  }

  my $resumed = Azure::SDK::Core::Pager->new(
      continuation_token => $saved_token,
      fetch_page => $fetch_page,
  );

=head1 DESCRIPTION

Fetches no data until C<next_page> or C<next_item> is called. Each page remains
the only collection retained by the pager, so traversing a large result set does
not require materializing every item.

The fetch callback receives the opaque continuation token for the requested
page and must return an L<Azure::SDK::Core::Page>. Repeated continuation tokens
throw instead of allowing an infinite request loop.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item * C<fetch_page>

Required code reference that accepts a continuation token and returns a page.

=item * C<continuation_token>

Optional opaque token from which the first request resumes.

=back

=head1 METHODS

=head2 next_page

Fetches and returns the next page, or C<undef> after the last page.

=head2 next_item

Returns the next item, fetching pages as needed, or C<undef> after the last
item. Azure SDK model collections are expected to contain defined values.

=head2 has_more

True while another page may be fetched. Before the first request this is true;
after fetching a page without a continuation token it is false.

=head2 continuation_token

The token that the next page request will use, or C<undef> when exhausted.
Before the first request this is the constructor's resume token.

=head2 current_page

The most recently fetched page, or C<undef> before the first request.

=head2 items

The current page's item array reference, or an empty array before the first
request.

=head1 SEE ALSO

L<Azure::SDK::Core::Page>

=cut