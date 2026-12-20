package HTTP::API::Core::Pagination;

use strict;
use warnings;
use Scalar::Util qw(blessed);
use HTTP::API::Core::_Query qw(_append_query);

sub new {
    my $class = shift;
    die "pagination options must be key/value pairs\n" if @_ % 2;
    for (my $i = 0; $i < @_; $i += 2) {
        die "pagination option names must be scalars\n" if ref($_[$i]) ne '';
    }
    my %args = @_;
    die "client is required\n" if !defined $args{client};
    my $client = delete $args{client};
    my $path   = delete $args{path};
    die "path is required\n" if !defined $path;
    die "path must be a scalar\n" if ref($path) ne '';

    my $mode = delete($args{mode});
    die "mode must be a scalar\n" if ref($mode) ne '';
    $mode = 'next_url' if !defined($mode) || $mode eq '';
    die "unsupported pagination mode: $mode\n"
        if $mode ne 'next_url' && $mode ne 'page'
        && $mode ne 'cursor' && $mode ne 'offset';

    my $items = delete($args{items});
    $items = 'items' if !defined $items;

    for my $flag (qw(response_aware_extractors allow_cross_origin)) {
        die "$flag must be a scalar\n" if ref($args{$flag}) ne '';
    }

    my $self = bless {
        client          => $client,
        path            => $path,
        mode            => $mode,
        items           => $items,
        next            => exists($args{next}) ? delete($args{next})
                            : ($mode eq 'cursor' ? 'next_cursor' : 'next'),
        has_more        => delete($args{has_more}),
        total           => delete($args{total}),
        response_aware_extractors => delete($args{response_aware_extractors}) ? 1 : 0,
        allow_cross_origin => delete($args{allow_cross_origin}) ? 1 : 0,
        page_param      => exists($args{page_param}) ? delete($args{page_param}) : 'page',
        page_size_param => exists($args{page_size_param}) ? delete($args{page_size_param}) : 'per_page',
        page_size       => delete($args{page_size}),
        max_pages       => delete($args{max_pages}),
        current_page    => exists($args{start_page}) ? delete($args{start_page}) : 1,
        offset_param    => exists($args{offset_param}) ? delete($args{offset_param}) : 'offset',
        current_offset  => exists($args{start_offset}) ? delete($args{start_offset}) : 0,
        cursor_param    => exists($args{cursor_param}) ? delete($args{cursor_param}) : 'cursor',
        cursor          => delete($args{cursor}),
        query           => exists($args{query}) ? delete($args{query}) : {},
        request         => exists($args{request}) ? delete($args{request}) : {},
        buffer          => [],
        finished        => 0,
        pages_fetched   => 0,
        seen            => {},
    }, $class;

    _validate_pagination_options($self);
    die "unknown pagination option: $_\n" for sort keys %args;
    return $self;
}

sub _validate_pagination_options {
    my ($self) = @_;
    for my $name (qw(items next has_more total)) {
        next if !defined $self->{$name};
        die "pagination $name extractor must be a code reference or scalar path\n"
            if ref($self->{$name}) ne '' && ref($self->{$name}) ne 'CODE';
    }
    for my $name (qw(page_param page_size_param cursor_param offset_param)) {
        die "pagination $name must be a non-empty scalar\n"
            if !defined($self->{$name}) || ref($self->{$name}) ne '' || $self->{$name} eq '';
    }

    die "cursor must be a scalar or undef\n"
        if defined($self->{cursor}) && ref($self->{cursor}) ne '';
    die "query must be a hash reference\n" if ref($self->{query}) ne 'HASH';
    die "request must be a hash reference\n" if ref($self->{request}) ne 'HASH';
    for my $name (qw(page_size max_pages)) {
        next if !defined $self->{$name};
        die "$name must be a positive integer\n" if !_positive_integer($self->{$name});
    }
    die "start_page must be a positive integer\n"
        if !_positive_integer($self->{current_page});
    die "start_offset must be a non-negative integer\n"
        if !_non_negative_integer($self->{current_offset});
    return;
}

sub _positive_integer {
    my ($value) = @_;
    return _non_negative_integer($value) && $value >= 1;
}

sub _non_negative_integer {
    my ($value) = @_;
    return defined($value) && ref($value) eq '' && $value =~ /\A[0-9]+\z/;
}

sub next {
    my ($self) = @_;
    my ($has_item, $item) = $self->_take_item;
    return $item;
}

# Keep item availability separate from item value: a decoded JSON null
# is undef, but it is still a real item in the page.
sub _take_item {
    my ($self) = @_;
    while (!@{ $self->{buffer} }) {
        return (0, undef) if $self->{finished};
        $self->_fetch_page;
    }
    return (1, shift @{ $self->{buffer} });
}

sub all {
    my ($self) = @_;
    my @items;
    while (1) {
        my ($has_item, $item) = $self->_take_item;
        last if !$has_item;
        push @items, $item;
    }
    return wantarray ? @items : \@items;
}

sub _fetch_page {
    my ($self) = @_;
    # A page limit guards against a server that keeps reporting more pages,
    # including empty pages with has_more set. Do not send another request.
    die "pagination maximum page count exceeded\n"
        if defined($self->{max_pages})
        && $self->{pages_fetched} >= $self->{max_pages};
    my $url = $self->_request_url;
    my ($response, $data);
    my $ok = eval {
        $response = $self->{client}->get($url, %{ $self->{request} });
        $data = $response->json;
        1;
    };
    if (!$ok) {
        my $error = $@;
        my $error_class = blessed($error);
        if (defined($error_class) && $error->isa('HTTP::API::Core::Error')) {
            $error->{_diagnostic_pagination} = {
                mode => $self->{mode},
                pages_fetched => $self->{pages_fetched},
                ($self->{mode} eq 'offset' ? (offset => $self->{current_offset}) : ()),
                ($self->{mode} eq 'page' ? (page => $self->{current_page}) : ()),
                (defined $self->{page_size} ? (page_size => $self->{page_size}) : ()),
            };
        }
        die $error;
    }
    my $items = _extract($data, $self->{items}, $response, $self->{response_aware_extractors});

    die "pagination items extractor must return an array reference\n" if ref($items) ne 'ARRAY';

    # Snapshot items before calling any continuation extractor. Commit the
    # page, including its loop history, only after all checks succeed.
    my $buffer = [ @$items ];
    my ($visited, $field, $value);
    if ($self->{mode} eq 'next_url' || $self->{mode} eq 'cursor') {
        $visited = $self->{mode} eq 'next_url' ? $url : $self->{cursor};
        ($field, $value) = $self->_continuation_update($data, $response, $visited);
    }
    else {
        ($field, $value) = $self->_numbered_page_update($data, $response, scalar @$items);
    }

    $self->{seen}{$visited} = 1 if defined($visited) && $visited ne '';
    $self->{$field} = $value;
    $self->{buffer} = $buffer;
    ++$self->{pages_fetched};
}

sub _continuation_update {
    my ($self, $data, $response, $current) = @_;
    my $next = _extract($data, $self->{next}, $response, $self->{response_aware_extractors});
    my $is_url = $self->{mode} eq 'next_url';
    my $label = $is_url ? 'next URL' : 'cursor';
    die "pagination $label continuation must be a scalar\n" if ref($next) ne '';
    return (finished => 1) if !defined($next) || $next eq '';

    $self->_guard_next_url_origin($next) if $is_url;
    # The current page is not in the committed history yet. Check it
    # explicitly so even the first URL or a supplied cursor cannot loop.
    if ((defined($current) && $next eq $current) || exists $self->{seen}{$next}) {
        my $type = $is_url ? 'url' : 'cursor';
        die "pagination continuation repeated: $type\n";
    }
    return $is_url ? (path => $next) : (cursor => $next);
}

sub _numbered_page_update {
    my ($self, $data, $response, $count) = @_;
    my $offset_mode = $self->{mode} eq 'offset';
    # A service may return fewer items than requested. Advance by the
    # returned count, even when an explicit total overrides the size hint.
    my $next_offset = $offset_mode ? $self->{current_offset} + $count : undef;
    my $has_more;
    if ($offset_mode && defined $self->{total}) {
        my $total = _extract($data, $self->{total}, $response, $self->{response_aware_extractors});
        die "pagination total extractor must return a non-negative integer\n"
            if !_non_negative_integer($total);
        $has_more = $next_offset < $total;
    }
    elsif (defined $self->{has_more}) {
        $has_more = _extract($data, $self->{has_more}, $response, $self->{response_aware_extractors});
    }
    else {
        $has_more = $count >= (defined $self->{page_size} ? $self->{page_size} : 1);
    }

    # Only page numbers can advance past an empty page with has_more set.
    return (finished => 1) if !$has_more || ($offset_mode && !$count);
    return (current_offset => $next_offset) if $offset_mode;
    return (current_page => $self->{current_page} + 1);
}

sub _request_url {
    my ($self) = @_;
    return $self->{path} if $self->{mode} eq 'next_url' && $self->{pages_fetched};

    my %query = %{ $self->{query} };
    if ($self->{mode} eq 'page') {
        $query{ $self->{page_param} } = $self->{current_page};
        $query{ $self->{page_size_param} } = $self->{page_size} if defined $self->{page_size};
    }
    elsif ($self->{mode} eq 'offset') {
        $query{ $self->{offset_param} } = $self->{current_offset};
        $query{ $self->{page_size_param} } = $self->{page_size} if defined $self->{page_size};
    }
    elsif ($self->{mode} eq 'cursor' && defined($self->{cursor}) && $self->{cursor} ne '') {
        $query{ $self->{cursor_param} } = $self->{cursor};
    }

    return _append_query($self->{path}, \%query);
}

sub _guard_next_url_origin {
    my ($self, $next) = @_;
    return if $self->{allow_cross_origin};
    return if $next !~ m{\Ahttps?://}i;

    my $base = $self->{client}->base_url;
    return if !defined($base) || $base !~ m{\A(https?)://([^/?#]+)}i;
    my ($base_scheme, $base_authority) = (lc($1), lc($2));

    die "invalid pagination continuation URL\n"
        if $next !~ m{\A(https?)://([^/?#]+)}i;
    my ($next_scheme, $next_authority) = (lc($1), lc($2));

    # Explicit default ports (including leading zeros) and omitted ports
    # represent the same origin. Keep other authority forms conservative.
    if ($base_scheme eq $next_scheme) {
        my $default_port = $base_scheme eq 'https' ? 443 : 80;
        $base_authority =~ s/:0*$default_port\z//;
        $next_authority =~ s/:0*$default_port\z//;
    }
    # The server-controlled continuation may contain credentials.
    die "cross-origin pagination continuation rejected\n"
        if $base_scheme ne $next_scheme || $base_authority ne $next_authority;
}

sub _extract {
    my ($data, $extractor, $response, $response_aware) = @_;
    return $response_aware ? $extractor->($data, $response) : $extractor->($data)
        if ref($extractor) eq 'CODE';
    return $data if !defined($extractor) || $extractor eq '';

    my $value = $data;
    for my $part (split /\./, $extractor) {
        return undef if !defined $value;
        if (ref($value) eq 'HASH') {
            $value = $value->{$part};
        }
        elsif (ref($value) eq 'ARRAY' && $part =~ /\A[0-9]+\z/) {
            $value = $value->[$part];
        }
        else {
            return undef;
        }
    }
    return $value;
}

1;

__END__

=head1 NAME

HTTP::API::Core::Pagination - Iterate through HTTP API response pages

=head1 SYNOPSIS

    my $pager = $api->paginate(
        '/users',
        mode      => 'page',
        page_size => 100,
        max_pages => 50,
    );

    my $items = $pager->all;

=head1 DESCRIPTION

Provides lazy, synchronous pagination for C<next_url>, C<page>, C<cursor>,
and C<offset> APIs. Requests are issued only when more items are needed.
The default mode is C<next_url>. See L<HTTP::API::Core> for the client
interface.

=head1 METHODS

=head2 new

    my $pager = HTTP::API::Core::Pagination->new(
        client => $api,
        path   => '/users',
        mode   => 'next_url',
        items  => 'data.items',
        next   => 'links.next',
    );

Constructs a paginator without fetching a page. Normally use the client's
C<paginate> method. C<client> and C<path> are required.

C<items>, C<next>, C<has_more>, and C<total> accept dotted paths or code
references. A code reference receives the decoded body; with
C<response_aware_extractors> enabled, it also receives the response object.
The items extractor must return an array reference. An empty items path
selects the whole decoded body.

C<query> and C<request> are hash references. Query options are applied
when constructing page requests; subsequent C<next_url> continuations
are followed as returned. Request options are passed to the client on
every page. Absolute HTTP(S) continuation URLs are restricted to the
client's configured origin by default; C<allow_cross_origin> explicitly
opts out of that check.

C<page_size>, when supplied, must be a positive integer. Page numbering
starts at C<start_page> (default 1); offset numbering starts at
C<start_offset> (default 0) and advances by the actual returned item count.
For offset mode, an explicit C<total> takes precedence over C<has_more>.
C<max_pages> optionally limits the number of successfully validated pages.
The default is unlimited. If another page is needed after that limit,
an exception is raised before another request.

=head2 next

    my $item = $pager->next;

Returns the next item, or C<undef> at exhaustion. A decoded JSON null
item also returns C<undef>, so this interface cannot distinguish null
from exhaustion. Use C<all> if null items must be preserved.

=head2 all

    my $items = $pager->all;
    my @items = $pager->all;

Consumes the remaining items. Returns an array reference in scalar
context or a list in list context. JSON null items are preserved as
C<undef> elements. Items already consumed through C<next> are not returned
again.

=head1 ERRORS

Malformed item or continuation metadata, repeated continuations and
page limit violations raise exceptions. A page is committed only after
its response and continuation have been validated; a failed page does
not advance the iterator or consume its page allowance. A subsequent
call may retry that page. Earlier successful pages remain consumed.

Continuation errors do not include the rejected URL or cursor value,
which could contain sensitive data.

=head1 SEE ALSO

L<HTTP::API::Core>

=cut
