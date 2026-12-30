package VPNDetection::Database;

use strict;
use warnings;

use Carp ();

use VPNDetection::Error;

our $VERSION = '4.3.2';

# The formats a dataset is published in. Anything else is refused before it
# reaches the API, whose 400 would cost a round trip and name nothing to act on.
use constant FORMATS => qw(csvgz mmdb);
my %FORMAT = map { $_ => 1 } FORMATS;

# The values `list` reports for standing and license_type, so a caller can branch
# on each without spelling the list. license_type is undef for an unlicensed family.
use constant STANDINGS => qw(expired licensed unlicensed);
use constant LICENSE_TYPES => qw(evaluation standard redistribute);

# Every dataset FAMILY, its `standing` saying which your organization is licensed
# for. A license covers a family, while a download names one of its versions, so
# the IDs the download and checksum calls take come from each family's
# `versions`.
sub list {
    my $self = shift;
    $self->_assert_blocking_ok('list');
    return $self->{client}->_wait($self->list_p(@_));
}

sub list_p {
    my ($self, %options) = @_;
    return $self->_body_p('list', \%options, '/api/v1/database/list');
}

# What is inside one dataset: schema, samples, row count and per-format sizes.
sub metadata {
    my $self = shift;
    $self->_assert_blocking_ok('metadata');
    return $self->{client}->_wait($self->metadata_p(@_));
}

sub metadata_p {
    my ($self, $id, %options) = @_;
    Carp::croak('database->metadata: expected a dataset id') if !defined $id || !length $id;
    return $self->_body_p('metadata', \%options, '/api/v1/database/metadata', id => $id);
}

# The digests published alongside one dataset file.
#
# Returns the WHOLE set rather than one algorithm: which digests a dataset
# publishes is the API's choice, not ours, and picking one here is how a caller
# ends up holding undef against a perfectly healthy API.
sub checksums {
    my $self = shift;
    $self->_assert_blocking_ok('checksums');
    return $self->{client}->_wait($self->checksums_p(@_));
}

sub checksums_p {
    my ($self, $id, $format, %options) = @_;
    _assert_dataset('checksums', $id, $format);
    return $self->_body_p(
        'checksums', \%options, '/api/v1/database/checksum', id => $id, format => $format,
    );
}

# Your organization's recent download attempts, newest first.
sub downloads {
    my $self = shift;
    $self->_assert_blocking_ok('downloads');
    return $self->{client}->_wait($self->downloads_p(@_));
}

sub downloads_p {
    my ($self, %options) = @_;
    my $limit = delete $options{limit};
    return $self->_body_p(
        'downloads', \%options, '/api/v1/database/downloads',
        defined $limit ? (limit => $limit) : (),
    );
}

# The time-limited URL for one dataset file.
#
# The URL is returned rather than the bytes, so the caller decides how to
# transfer a file that routinely runs to gigabytes. The link authorizes the START
# of a transfer, so one already running is not interrupted when it lapses.
sub download_url {
    my $self = shift;
    $self->_assert_blocking_ok('download_url');
    return $self->{client}->_wait($self->download_url_p(@_));
}

sub download_url_p {
    my ($self, $id, $format, %options) = @_;
    _assert_dataset('download_url', $id, $format);
    my $client = $self->{client};
    $client->_check_options('database->download_url', \%options, 'build', 'retries', 'timeout');
    my $url = $client->_url(
        '/api/v1/database/download', id => $id, format => $format,
        defined $options{build} ? (build => $options{build}) : (),
    );
    my $retries = defined $options{retries} ? $options{retries} : $client->{retries};
    return $client->_retry_p($retries, sub {
        $client->_get_p($url, $options{timeout})->then(sub {
            my $res = shift->res;
            return _location($client, $res) if $res->code == 302;
            # A 2xx here means the user agent followed the redirect and read the
            # dataset into memory. Naming the cause beats reporting a shape
            # mismatch a caller cannot act on.
            die VPNDetection::Error->new(
                kind => 'server_error', status => $res->code,
                message => 'expected a redirect to object storage but got '
                    . $res->code . '; the user agent must not follow redirects',
            ) if $res->is_success;
            die VPNDetection::Error->from_response($res->code, $res->headers, $res->json);
        });
    });
}

# Stream one dataset file to a path, and return the bytes written.
sub download {
    my $self = shift;
    $self->_assert_blocking_ok('download');
    return $self->{client}->_wait($self->download_p(@_));
}

sub download_p {
    my ($self, $id, $format, $path, %options) = @_;
    # Everything a caller can get wrong is refused before the file is opened, so
    # a mistyped ID cannot leave a stray .part behind.
    _assert_dataset('download', $id, $format);
    $self->{client}->_check_options('database->download', \%options, 'build', 'retries');
    Carp::croak('database->download: expected a destination path')
        if !defined $path || !length $path;

    # The bytes land beside the destination and are renamed into place, so a
    # transfer that dies half way leaves no short file that reads as a whole
    # dataset. Opened BEFORE the request: an unwritable path costs no quota.
    my $partial = "$path.part";
    open my $handle, '>', $partial
        or Carp::croak("database->download: cannot open $partial: $!");
    binmode $handle;

    return $self->_transfer_p('download', $id, $format, \%options, sub {
        # Never retried, since bytes have arrived: it reaches the caller as the
        # VPNDetection::Error a broken transfer is, saying what failed.
        print {$handle} $_[0] or die "could not write the dataset to $partial: $!\n";
    })->then(sub {
        my $written = shift;
        close $handle or die "could not write the dataset to $partial: $!\n";
        rename $partial, $path or die "could not move the dataset into place at $path: $!\n";
        return $written;
    })->catch(sub {
        # A failed close or rename dies with a string; every failure reaches the
        # caller as the library's error.
        my $error = VPNDetection::Error->wrap(shift);
        close $handle;
        unlink $partial;
        die $error;
    });
}

# One dataset file's bytes, in memory.
sub download_bytes {
    my $self = shift;
    $self->_assert_blocking_ok('download_bytes');
    return $self->{client}->_wait($self->download_bytes_p(@_));
}

sub download_bytes_p {
    my ($self, $id, $format, %options) = @_;
    _assert_dataset('download_bytes', $id, $format);
    my $bytes = '';
    return $self->_transfer_p('download_bytes', $id, $format, \%options, sub {
        $bytes .= $_[0];
    })->then(sub { return $bytes });
}

sub _new {
    my ($class, $client) = @_;
    return bless { client => $client }, $class;
}

# The 302 is followed as a SECOND request. `retries` covers it only until the
# first byte reaches the caller: object storage failing before that is retried
# like any 5xx, but a transfer that dies part way is not repeated, or the second
# copy would append to the bytes already written. A per-call `timeout` is refused
# rather than spent on the link call alone, where a caller would read it as
# bounding the transfer, which nothing does.
sub _transfer_p {
    my ($self, $method, $id, $format, $options, $on_chunk) = @_;
    my $client = $self->{client};
    $client->_check_options("database->$method", $options, 'build', 'retries');
    my $retries = defined $options->{retries} ? $options->{retries} : $client->{retries};
    my $delivered = 0;
    my $count = sub {
        $delivered += length $_[0];
        $on_chunk->(@_);
    };
    return $self->download_url_p($id, $format, %$options)->then(sub {
        my $url = shift;
        return $client->_retry_p($retries, sub { $client->_stream_p($url, $count) }, sub { !$delivered });
    });
}

# The member each call returns from one level down, or undef for a call that
# returns the whole answer, and the shape the whole answer must have: the pinned
# spec's schemas, as VPNDetection's _nonconforming reads them. A member the spec
# requires and never sends as null is required, one it requires and lets be null is
# SENT, an optional one may be absent or null, and every one present has the spec's
# type at every depth, so a
# version served as "3" fails the call rather than reaching the caller as a
# string (3.8.0). A `date` or `date-time` member is RFC 3339's, as its `format`
# says, on a day that exists. `standing`, `license_type`, `format` and `outcome` stay
# strings, open sets as the spec documents them, and a sample row is a hash
# whatever its columns.
# A shape's third element for a member that may be null and must be in the answer all the same:
# an `expires` left out is not an `expires` of null, which means never.
use constant SENT => 3;

my $VERSION_SHAPE = [fields => [
    [id => ['string'], 1], [version => ['integer'], 1], [summary => ['string']],
    [formats => [list => [fields => [[format => ['string'], 1], [bytes => ['integer'], SENT]]]], 1],
    [sample_formats => [list => ['string']]],
]];
my $DATABASE_SHAPE = [fields => [
    [base => ['string'], 1], [name => ['string'], 1], [summary => ['string'], 1],
    [license_type => ['string'], SENT], [starts => ['date-time'], SENT], [expires => ['date-time'], SENT],
    [renews_at => ['date-time'], SENT], [notice_due_at => ['date-time'], SENT], [in_term => ['boolean'], 1],
    [standing => ['string'], 1], [open => ['boolean'], 1], [versions => [list => $VERSION_SHAPE], 1],
]];
my $COLUMN_SHAPE = [fields => [[name => ['string'], 1], [type => ['string'], 1], [description => ['string']]]];
my $METADATA_SHAPE = [fields => [
    [id => ['string'], 1], [update_freq => ['string']], [updated => ['date'], 1],
    [entries => ['integer'], 1], [schema => [map_of => [list => $COLUMN_SHAPE]], 1],
    [sample => [map_of => [list => ['object']]]], [size => [map_of => ['integer']]],
    [sample_size => [map_of => ['integer']]], [sample_entries => ['integer']],
]];
my $CHECKSUMS_SHAPE = [fields => [
    [id => ['string'], 1], [format => ['string'], 1],
    [checksums => [fields => [map { [$_ => ['string'], 1] } qw(md5 sha1 sha256 sha512)]], 1],
]];
my $DOWNLOAD_SHAPE = [fields => [
    [dataset_id => ['string'], 1], [format => ['string'], 1], [outcome => ['string'], 1],
    [sample => ['boolean'], 1], [open => ['boolean'], 1], [bytes => ['integer'], SENT],
    [http_status => ['integer'], SENT], [apikey_id => ['string'], SENT], [client_ip => ['string'], SENT],
    [user_agent => ['string'], SENT],
    [created => ['date-time'], 1],
]];
my %UNWRAP = (
    list => [databases => [fields => [[databases => [list => $DATABASE_SHAPE], 1]]]],
    metadata => [undef, $METADATA_SHAPE],
    checksums => [checksums => $CHECKSUMS_SHAPE],
    downloads => [downloads => [fields => [[downloads => [list => $DOWNLOAD_SHAPE], 1]]]],
);

sub _body_p {
    my ($self, $method, $options, $path, @query) = @_;
    my $client = $self->{client};
    $client->_check_options("database->$method", $options, 'retries', 'timeout');
    my $url = $client->_url($path, @query);
    my $retries = defined $options->{retries} ? $options->{retries} : $client->{retries};
    my @unwrap = @{ $UNWRAP{$method} || [] };
    return $client->_retry_p($retries, sub { $client->_json_p($url, undef, $options->{timeout}, @unwrap) });
}

sub _assert_dataset {
    my ($method, $id, $format) = @_;
    Carp::croak("database->$method: expected a dataset ID") if !defined $id || !length $id;
    Carp::croak("database->$method: expected a format") if !defined $format || !length $format;
    return if $FORMAT{$format};
    # Repeated only when it is as short as a format's name: an API key passed in its
    # place would reach a log.
    my $said = $format =~ /\A[A-Za-z0-9._-]{1,16}\z/ ? "'$format'" : 'the format given';
    Carp::croak("database->$method: $said is not a published format; expected one of " . join(', ', FORMATS));
}

sub _location {
    my ($client, $res) = @_;
    my $location = $res->headers->location;
    die VPNDetection::Error->new(
        kind => 'server_error', status => $res->code,
        message => 'the API redirected without a Location header',
    ) if !defined $location || !length $location;
    # The link is fetched as served, by a second request, so it has to be a whole
    # URL, or a path where the client itself runs on one, inside an application.
    # The message leaves the link out: its query is its signature.
    die VPNDetection::Error->new(
        kind => 'server_error', status => $res->code,
        message => 'the API redirected to a Location that is not an http or https URL',
    ) unless VPNDetection::_is_web_url($location)
        || (VPNDetection::_is_path($client->_hidden->{base_url}) && VPNDetection::_is_path($location));
    return $location;
}

sub _assert_blocking_ok {
    my ($self, $method) = @_;
    $self->{client}->_assert_blocking_ok("database->$method");
}

1;

__END__

=head1 NAME

VPNDetection::Database - the licensed dataset downloads

=head1 SYNOPSIS

    my $db = $client->database;

    my $databases = $db->list;
    my $id = $databases->[0]{versions}[0]{id};       # e.g. 'vpn_ip_v1'

    my $meta = $db->metadata($id);
    my $sums = $db->checksums($id, 'mmdb');

    my $url = $db->download_url($id, 'mmdb');       # transfer it yourself
    my $bytes = $db->download_bytes('cdn_ip_v1', 'csvgz');
    my $written = $db->download($id, 'mmdb', "./$id.mmdb");

=head1 DESCRIPTION

Every organization can download Tor IP, Relay IP and Relay Provider from the
start; the others need a license. Needs a key carrying the C<db.download>
scope. Reached through L<VPNDetection/database>.

Every method has a C<_p> twin returning a L<Mojo::Promise>, and every method
takes a per-call C<retries> option. Every method but the two transfers also
takes a per-call C<timeout> in seconds, replacing the client's for each attempt
of that call.

=head1 METHODS

=head2 FORMATS

    my @formats = VPNDetection::Database::FORMATS;    # ('csvgz', 'mmdb')

The formats a dataset is published in. A method taking a C<$format> croaks on
anything else before it makes a request.

=head2 STANDINGS

    my @standings = VPNDetection::Database::STANDINGS;    # ('expired', 'licensed', 'unlicensed')

Every C<standing> L</list> reports.

=head2 LICENSE_TYPES

    my @types = VPNDetection::Database::LICENSE_TYPES;    # ('evaluation', 'standard', 'redistribute')

Every C<license_type> L</list> reports. A family you hold no license for carries
C<undef> instead, which is not a member.

=head2 list

An array reference of every dataset B<family>, licensed or not: C<standing> says
which. A license is held against a family, and each family carries every version
of itself:

    {
        base => 'vpn_ip',               # what the license is held against
        name => 'VPN IP',
        summary => 'IP ranges observed as VPN infrastructure.',
        license_type => 'standard',   # evaluation/standard/redistribute, or undef
        starts => '2026-09-04T07:49:45.118Z',
        expires => undef,               # undef when the license does not expire
        renews_at => undef,             # when a rolling license next turns over
        notice_due_at => undef,         # last day to give notice for that term
        in_term => 1,                   # false once the term has ended
        standing => 'licensed',         # licensed, expired or unlicensed
        versions => [
            {
                id => 'vpn_ip_v1',      # this is what you download
                version => 1,
                summary => 'IP ranges observed as VPN infrastructure.',
                formats => [{ format => 'csvgz', bytes => 111013959 }, ...],
                sample_formats => ['csvgz', 'mmdb'],
            },
        ],
    }

The ID every other method takes is C<< $version->{id} >>, never C<< $family->{base} >>.

=head2 metadata($id)

One dataset's document: C<updated>, C<entries>, per-format C<schema>, C<sample>
and C<size>. Poll it to decide whether today's build is worth fetching, and read
C<< $meta->{size}{$format} >> to size a transfer before starting it.

=head2 checksums($id, $format)

The whole digest set for one published file, as a hash reference keyed by
algorithm. Which algorithms appear varies by dataset, so read the one you want
off the hash rather than expecting a fixed set.

=head2 downloads(%options)

Your organization's recent download attempts, newest first. C<limit> caps the
number returned.

=head2 download_url($id, $format)

A time-limited URL for one dataset file. The API answers C<302> and this returns
the C<Location>; the bytes are yours to transfer however suits a file that can
run to gigabytes. The link authorizes the START of a transfer, so one already
running is not interrupted when it lapses.

C<build> names one build of the dataset, as a C<database.updated> webhook gives
it, so the file is the one whose C<sha256> the webhook carries; without it, the
build that is live. A build is kept 7 days, and one pruned since is a
C<bad_request> with status 410. C<download> and C<download_bytes> take it too.

    $db->download_url('vpn_ip_extended_v1', 'mmdb', build => '20261105.0t53s5');

=head2 download($id, $format, $path)

Streams one dataset file to C<$path> and returns the bytes written. Nothing
beyond one chunk is ever held, whatever the dataset weighs.

The bytes land in a neighboring C<.part> file that is renamed on completion, so a
transfer that dies half way leaves nothing behind that reads as a whole dataset.
A body that stops early is raised rather than accepted: the file is never left
short and silent.

A file that cannot be written, closed or moved into place is raised as a
C<network> L<VPNDetection::Error> whose message names the cause. Its
C<retryable> is true, but asking again fetches the whole file again, so fix the
disk or the path first.

=head2 download_bytes($id, $format)

Downloads one dataset file and returns its bytes.

B<This holds the entire file in memory>, and a dataset can run to gigabytes.
Read its size off L</metadata($id)> first, and use C<download> for anything
large.

=head1 TRANSFERS

C<download_url> hands out a presigned link, and C<download> and C<download_bytes>
follow it as a second request carrying B<no credential>: the link authorizes
itself, so forwarding the API key would hand it to a host with no business
holding it.

C<retries> covers that transfer only until its first byte reaches you: object
storage failing before then is retried like any server error, but a transfer
that dies part way is not repeated, since a second copy would append to the bytes
already written. The per-request timeout that bounds a lookup is lifted for it,
which is why C<download> and C<download_bytes> refuse a per-call C<timeout>.

=cut
