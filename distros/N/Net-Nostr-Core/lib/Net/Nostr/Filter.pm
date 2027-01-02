package Net::Nostr::Filter;

use strictures 2;

use Net::Nostr::_ConstructorArgs ();

use Carp qw(croak);

my @SCALAR_FIELDS  = qw(since until limit search);
my @LIST_FIELDS    = qw(ids authors kinds);
my %HEX64_REQUIRED = map { $_ => 1 } qw(ids authors e p);

sub _validate_hex64 {
    my ($field, $values) = @_;
    for my $v (@$values) {
        croak "$field: '$v' is not 64-char lowercase hex"
            unless $v =~ /\A[0-9a-f]{64}\z/;
    }
}

sub _validate_kinds {
    my ($values) = @_;
    for my $v (@$values) {
        croak "kinds: '$v' is not a valid kind (integer 0-65535)"
            unless defined $v && $v =~ /\A[0-9]+\z/ && $v >= 0 && $v <= 65535;
    }
}

sub _validate_non_negative_int {
    my ($field, $value) = @_;
    croak "$field must be a non-negative integer"
        unless defined $value && $value =~ /\A[0-9]+\z/;
}

use Class::Tiny qw(since until limit search _tag_filters);

# Read-only accessors for list fields that return shallow copies.
for my $field (@LIST_FIELDS) {
    no strict 'refs';
    *$field = sub {
        my $self = shift;
        croak "$field is read-only" if @_;
        return defined $self->{$field} ? [@{$self->{$field}}] : undef;
    };
}

sub new {
    my $class = shift;
    my %args = Net::Nostr::_ConstructorArgs::normalize(@_);
    {
        my %known = map { $_ => 1 } (@SCALAR_FIELDS, @LIST_FIELDS);
        my @unknown = grep { !$known{$_} && !/\A#[a-zA-Z][a-zA-Z0-9_]*\z/ } keys %args;
        croak "unknown argument(s): " . join(', ', sort @unknown) if @unknown;
    }
    my $self = bless {}, $class;

    for my $f (@SCALAR_FIELDS) {
        if (exists $args{$f}) {
            _validate_non_negative_int($f, $args{$f})
                if $f eq 'since' || $f eq 'until' || $f eq 'limit';
            croak "search must be a string" if $f eq 'search' && ref($args{$f});
            $self->$f($args{$f});
            # Pre-parse and lowercase search terms for O(1) matching
            if ($f eq 'search' && defined $args{$f} && length $args{$f}) {
                my $parsed = $self->parse_search_extensions($args{$f});
                $self->{_search_terms} = [map { lc($_) } @{$parsed->{terms}}];
            }
        }
    }
    for my $f (@LIST_FIELDS) {
        if (exists $args{$f}) {
            croak "$f must be a non-empty array"
                unless ref($args{$f}) eq 'ARRAY' && @{$args{$f}};
            _validate_hex64($f, $args{$f}) if $HEX64_REQUIRED{$f};
            if ($f eq 'kinds') {
                _validate_kinds($args{$f});
                $self->{$f} = [map { 0 + $_ } @{$args{$f}}];
            } else {
                $self->{$f} = [@{$args{$f}}];
            }
            # Index the same normalized values that accessors return.
            $self->{"_${f}_set"} = { map { $_ => 1 } @{$self->{$f}} };
        }
    }

    # extract #<tag-name> tag filters
    my %tf;
    for my $k (keys %args) {
        if ($k =~ /\A#([a-zA-Z][a-zA-Z0-9_]*)\z/) {
            croak "$k must be a non-empty array"
                unless ref($args{$k}) eq 'ARRAY' && @{$args{$k}};
            _validate_hex64("#$1", $args{$k}) if $HEX64_REQUIRED{$1};
            $tf{$1} = [@{$args{$k}}];
        }
    }
    $self->_tag_filters(\%tf) if %tf;

    return $self;
}

sub tag_filter {
    my ($self, $letter) = @_;
    my $tf = $self->_tag_filters;
    return ($tf && $tf->{$letter}) ? [@{$tf->{$letter}}] : undef;
}

sub matches {
    my ($self, $event) = @_;

    if ($self->{_ids_set}) {
        return 0 unless $self->{_ids_set}{$event->id};
    }

    if ($self->{_authors_set}) {
        return 0 unless $self->{_authors_set}{$event->pubkey};
    }

    if ($self->{_kinds_set}) {
        return 0 unless $self->{_kinds_set}{$event->kind};
    }

    if (defined $self->{since}) {
        return 0 unless $event->created_at >= $self->{since};
    }

    if (defined $self->{until}) {
        return 0 unless $event->created_at <= $self->{until};
    }

    if ($self->{_search_terms} && @{$self->{_search_terms}}) {
        my $content = lc($event->content // '');
        for my $term (@{$self->{_search_terms}}) {
            return 0 unless index($content, $term) >= 0;
        }
    }

    if ($self->{_tag_filters}) {
        for my $letter (keys %{ $self->{_tag_filters} }) {
            my $filter_values = $self->{_tag_filters}{$letter};
            # Build hash set of event's tag values for this letter
            my %event_vals;
            for my $tag (@{ $event->_tags }) {
                next unless @$tag >= 2 && $tag->[0] eq $letter;
                $event_vals{$tag->[1]} = 1;
            }
            my $found = 0;
            for my $fv (@$filter_values) {
                if ($event_vals{$fv}) {
                    $found = 1;
                    last;
                }
            }
            return 0 unless $found;
        }
    }

    return 1;
}

sub matches_any {
    my ($class, $event, @filters) = @_;
    for my $f (@filters) {
        return 1 if $f->matches($event);
    }
    return 0;
}

sub parse_search_extensions {
    my ($class, $search_str) = @_;
    my (@terms, %extensions);
    return { terms => \@terms, extensions => \%extensions }
        unless defined $search_str && length $search_str;

    for my $word (split /\s+/, $search_str) {
        next unless length $word;
        if ($word =~ /^([a-zA-Z_]+):(.+)$/) {
            $extensions{$1} = $2;
        } else {
            push @terms, $word;
        }
    }
    return { terms => \@terms, extensions => \%extensions };
}

# Local copies must survive another constructor pass. Numeric wire
# conversion can turn large decimal strings into scientific notation.
sub _copy_args {
    my ($self) = @_;
    my %h;

    for my $f (@LIST_FIELDS) {
        $h{$f} = [@{$self->{$f}}]
            if defined $self->{$f};
    }
    for my $f (@SCALAR_FIELDS) {
        my $val = $self->$f;
        next unless defined $val;
        $val =~ s/\A0+(?=[0-9])// unless $f eq 'search';
        $h{$f} = $val;
    }

    if ($self->_tag_filters) {
        for my $letter (keys %{ $self->_tag_filters }) {
            $h{"#$letter"} = [@{$self->_tag_filters->{$letter}}];
        }
    }

    return \%h;
}

sub to_hash {
    my ($self) = @_;
    my $h = $self->_copy_args;
    for my $field (qw(since until limit)) {
        $h->{$field} = 0 + $h->{$field} if exists $h->{$field};
    }
    return $h;
}

1;

__END__

=head1 NAME

Net::Nostr::Filter - Nostr event filter for subscriptions and queries

=head1 SYNOPSIS

    use Net::Nostr::Filter;

    my $filter = Net::Nostr::Filter->new(
        kinds   => [1],
        authors => ['a' x 64],
        since   => time() - 3600,
        limit   => 50,
    );

    # Check if an event matches
    if ($filter->matches($event)) { ... }

    # Tag filters use #<tag-name> syntax
    my $filter = Net::Nostr::Filter->new(
        '#t' => ['nostr', 'perl'],
    );

    # Multi-letter tag names are supported
    my $filter = Net::Nostr::Filter->new(
        '#overnet_et' => ['chat'],
    );

    # Retrieve a tag filter
    my $values = $filter->tag_filter('t');  # ['nostr', 'perl']

    # Multiple filters act as OR conditions
    my $f1 = Net::Nostr::Filter->new(kinds => [1]);
    my $f2 = Net::Nostr::Filter->new(kinds => [0]);
    if (Net::Nostr::Filter->matches_any($event, $f1, $f2)) { ... }

=head1 DESCRIPTION

Implements Nostr event filtering as defined by NIP-01, with NIP-50 search
support. All conditions within a single filter are AND-ed together. Multiple
filters in a subscription are OR-ed (use C<matches_any>).

=head1 CONSTRUCTOR

=head2 new

Accepts named arguments as either a flat list or a single hash reference.

    my $filter = Net::Nostr::Filter->new(
        ids     => ['a' x 64],
        authors => ['b' x 64],
        kinds   => [1, 2],
        since   => 1673361254,
        until   => 1673361999,
        limit   => 100,
        search  => 'best nostr apps',
        '#e'    => ['c' x 64],
        '#p'    => ['d' x 64],
        '#t'    => ['nostr'],
    );

All fields are optional. C<ids>, C<authors>, C<kinds>, and tag filters must
be non-empty array references. C<ids>, C<authors>, C<#e>, and C<#p> values
must be exactly 64 lowercase ASCII hex characters. C<kinds> values must be
integers between 0 and 65535. Decimal kind strings are normalized to
numbers before matching, so C<'01'> and C<1> select the same kind.
C<since>, C<until>, and C<limit> must be
non-negative integers. Integer fields accept only ASCII decimal digits.
C<search> must be a plain string (not a reference), or C<undef>. Tag filter
keys use the form C<#E<lt>nameE<gt>> where the name starts with an ASCII
letter and may contain ASCII letters, digits, and underscores (e.g. C<#t>,
C<#e>, C<#overnet_et>).

Hex strings, integer fields, and tag filter names are checked in full;
whitespace, including a trailing newline, is rejected rather than trimmed.
These format checks run during construction and croak on invalid values or
unknown arguments; no later C<validate()> call is required.

The C<search> field (NIP-50) is a human-readable query string. It may
contain C<key:value> extension pairs (e.g. C<language:en>). See
L</parse_search_extensions>.

=head1 METHODS

=head2 matches

    my $bool = $filter->matches($event);

Returns true if the event matches all conditions in this filter.
A tag filter compares only the first value after the tag name. Tags with
no value are skipped. An explicit empty string is a value.
When C<search> is set, performs case-insensitive matching of all search terms
against the event's C<content> field. Extension pairs (C<key:value>) in the
search string are ignored for client-side matching.

    my $filter = Net::Nostr::Filter->new(kinds => [1], since => 1000);
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => '',
        created_at => 2000, tags => [],
    );
    say $filter->matches($event);  # 1

    # NIP-50: search matching
    my $search_filter = Net::Nostr::Filter->new(search => 'nostr apps');
    my $note = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'best nostr apps for daily use',
        created_at => 1000, tags => [],
    );
    say $search_filter->matches($note);  # 1

=head2 matches_any

    my $bool = Net::Nostr::Filter->matches_any($event, @filters);

Class method. Returns true if the event matches any of the given filters
(OR logic).

=head2 tag_filter

    my $values = $filter->tag_filter('t');  # ['nostr'] or undef

Returns the arrayref of values for a tag filter, or C<undef> if that
tag name was not specified.

=head2 to_hash

    my $hash = $filter->to_hash;
    # { kinds => [1], authors => [...], '#t' => ['nostr'] }

Returns a hashref suitable for JSON encoding in a REQ message. Only
includes fields that were set. C<kinds>, C<since>, C<until>, and C<limit>
are exported as numeric scalars so JSON encoders preserve their wire types.
Conversion to a native number can round very large decimal values. Local
relay cursors copy the filter without this wire conversion.

=head2 ids

    my $ids = $filter->ids;  # arrayref or undef

Event ids to match. Events whose id exactly matches any of these
64-character lowercase hex strings are included.

=head2 authors

    my $authors = $filter->authors;  # arrayref or undef

Pubkeys to match. Events whose pubkey exactly matches any of these
64-character lowercase hex strings are included.

=head2 kinds

    my $kinds = $filter->kinds;  # arrayref or undef

Event kinds to match. Events with any of these kinds are included.

=head2 since

    my $since = $filter->since;  # Unix timestamp or undef

Lower bound (inclusive) on C<created_at>.

=head2 until

    my $until = $filter->until;  # Unix timestamp or undef

Upper bound (inclusive) on C<created_at>.

=head2 limit

    my $limit = $filter->limit;  # integer or undef

Maximum number of events to return. Applied after sorting by C<created_at>
descending.

=head2 search

    my $search = $filter->search;  # string or undef

NIP-50 search query string. See L</parse_search_extensions> for parsing
extension pairs from the search string.

=head2 parse_search_extensions

    my $result = Net::Nostr::Filter->parse_search_extensions(
        'best nostr apps language:en nsfw:false'
    );
    # $result->{terms}      = ['best', 'nostr', 'apps']
    # $result->{extensions} = { language => 'en', nsfw => 'false' }

Class method. Parses a NIP-50 search string and separates plain search terms
from C<key:value> extension pairs. Returns a hashref with C<terms> (arrayref)
and C<extensions> (hashref).

Supported extensions defined by NIP-50: C<include:spam>, C<domain:E<lt>domainE<gt>>,
C<language:E<lt>codeE<gt>>, C<sentiment:E<lt>valueE<gt>>, C<nsfw:E<lt>boolE<gt>>.

=head1 SEE ALSO

L<NIP-01|https://github.com/nostr-protocol/nips/blob/master/01.md>,
L<NIP-50|https://github.com/nostr-protocol/nips/blob/master/50.md>,
L<Net::Nostr>, L<Net::Nostr::Event>

=cut
