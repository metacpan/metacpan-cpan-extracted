package Typesense::Client;
$Typesense::Client::VERSION = '0.002';
use v5.38;
use warnings;

use Object::Pad;

use Mojo::UserAgent;
use Mojo::Promise;
use Mojo::Parameters;
use Mojo::JSON qw(encode_json);
use Mojo::Util qw(url_escape);
use Scalar::Util qw(blessed);
use Time::HiRes ();

use Typesense::Client::Error;
use Typesense::Client::Version;
use Typesense::Client::Collections;
use Typesense::Client::Documents;
use Typesense::Client::Aliases;
use Typesense::Client::Synonyms;
use Typesense::Client::Overrides;
use Typesense::Client::Analytics;
use Typesense::Client::Keys;
use Typesense::Client::SynonymSets;
use Typesense::Client::CurationSets;

## Typesense refuses a GET whose query string is longer than this ("Query
## string exceeds max allowed length of 4000"); search() switches to a POST
## through /multi_search past it.
use constant MAX_QUERY_STRING => 4000;

## :strict(params): an unknown constructor argument dies instead of being
## silently ignored. Without it a typo such as import_timeout for bulk_timeout
## leaves the default in place and nothing ever says so.
class Typesense::Client :strict(params) {

    field $url             :reader :param;
    field $api_key                 :param;

    ## Two timing profiles: a search that takes more than a second and a half
    ## is already useless for rendering a page, but a batch import needs
    ## minutes. Each one gets its own agent, so nothing is reconfigured hot.
    field $connect_timeout :reader :param = 0.3;
    field $request_timeout :reader :param = 1.5;
    field $bulk_timeout    :reader :param = 120;

    ## fail_open: instead of throwing, return undef and leave the error object
    ## in ->last_error. Meant for the search path of a web site, where the right
    ## answer to "the engine is down" is to serve something else, not a 500.
    field $fail_open       :reader :param = 0;

    ## Extra attempts after a refused connection or a 503, only for requests
    ## that can be repeated safely. Off by default: on a search page the right
    ## answer is usually the fallback, not a second wait.
    field $retries         :reader :param = 0;
    field $retry_delay     :reader :param = 0.1;

    field $ua              :param = undef;
    field $bulk_ua         :param = undef;

    field $last_error :reader = undef;

    ADJUST {
        $url =~ s{/+$}{};
        ## inactivity_timeout too: Mojo's default of 40 seconds would cut a long
        ## import, during which the server sends nothing, before bulk_timeout.
        $ua      //= Mojo::UserAgent->new(
            connect_timeout => $connect_timeout,
            request_timeout => $request_timeout,
            inactivity_timeout => $request_timeout,
        );
        $bulk_ua //= Mojo::UserAgent->new(
            connect_timeout => 2,
            request_timeout => $bulk_timeout,
            inactivity_timeout => $bulk_timeout,
        );
    }

    ## ---- resource delegates ----------------------------------------------

    field $_collections; method collections { $_collections //= Typesense::Client::Collections->new(client => $self) }
    field $_documents;   method documents   { $_documents   //= Typesense::Client::Documents->new(client => $self) }
    field $_aliases;     method aliases     { $_aliases     //= Typesense::Client::Aliases->new(client => $self) }
    field $_synonyms;    method synonyms    { $_synonyms    //= Typesense::Client::Synonyms->new(client => $self) }
    field $_overrides;   method overrides   { $_overrides   //= Typesense::Client::Overrides->new(client => $self) }
    field $_analytics;   method analytics   { $_analytics   //= Typesense::Client::Analytics->new(client => $self) }
    field $_keys;        method keys        { $_keys        //= Typesense::Client::Keys->new(client => $self) }

    ## Typesense v30 and later.
    field $_synonym_sets;  method synonym_sets  { $_synonym_sets  //= Typesense::Client::SynonymSets->new(client => $self) }
    field $_curation_sets; method curation_sets { $_curation_sets //= Typesense::Client::CurationSets->new(client => $self) }

    ## ---- HTTP core -------------------------------------------------------

    ## %opt: json (body to encode), raw (body sent verbatim, for JSONL),
    ##       bulk (use the long-timeout agent), raw_response (return the body
    ##       undecoded), ok_404 (a 404 is not an error: return {not_found=>1}),
    ##       not_found_400 (with ok_404: a 400 carrying exactly this message
    ##       also means "not there"; v30 answers some deletes that way),
    ##       legacy (the name of the v30 replacement for an endpoint v30
    ##       removed: on a 404 the server version is checked, so that the
    ##       caller learns the endpoint is gone instead of "not found"),
    ##       headers (extra request headers),
    ##       retries (overrides the constructor's), idempotent (a POST or PATCH
    ##       that may be retried; GET, PUT and DELETE always may),
    ##       on_read (called with each chunk of a successful body, which is
    ##       then not kept in memory).
    ##
    ## The caller's headers are merged last, so they win. That is deliberate:
    ## it is what lets one client send a per-request scoped key instead of
    ## building a second client for every tenant.
    method request ($method, $path, %opt) {
        return $self->_sync(sub { $self->_perform($method, $path, %opt) });
    }

    ## Runs blocking code whose failures are Typesense::Client::Error objects
    ## and applies fail_open to them. Everything below it simply dies; the
    ## promise methods do not pass through here, which is why they never touch
    ## last_error and always reject with their own error.
    method _sync ($code) {
        $last_error = undef;
        my $r;
        return $r if eval { $r = $code->(); 1 };
        my $err = $@;
        die $err unless blessed $err && $err->isa('Typesense::Client::Error');
        $last_error = $err;
        die $err unless $fail_open;
        return undef;
    }

    method _perform ($method, $path, %opt) {
        my $res;
        for (my $attempt = 0; ; $attempt++) {
            my ($agent, $tx) = $self->_transaction($method, $path, %opt);
            $res = eval { $agent->start($tx)->result };
            my $why = $@;
            if ($self->_may_retry($attempt, $method, $res, $why, %opt)) {
                Time::HiRes::sleep($self->_backoff($attempt));
                next;
            }
            $self->_transport_failure($method, $path, $why) unless $res;
            last;
        }
        if ($opt{legacy} && $res->code == 404) {
            my $v = eval { $self->server_version };
            $last_error = undef;    ## that lookup is not the caller's request
            $self->_removed($method, $path, $opt{legacy}) if $v && $v->major >= 30;
        }
        return $self->_response($method, $path, $res, %opt);
    }

    method request_p ($method, $path, %opt) { $self->_attempt_p(0, $method, $path, %opt) }

    method _attempt_p ($attempt, $method, $path, %opt) {
        my ($agent, $tx);
        my $built = eval { ($agent, $tx) = $self->_transaction($method, $path, %opt); 1 };
        return Mojo::Promise->reject($@) unless $built;
        return $agent->start_p($tx)->then(
            sub ($finished) { my $res = eval { $finished->result }; ($res, $@) },
            sub ($why)      { (undef, $why) },
        )->then(sub ($res, $why) {
            return Mojo::Promise->timer($self->_backoff($attempt))
                                ->then(sub { $self->_attempt_p($attempt + 1, $method, $path, %opt) })
                if $self->_may_retry($attempt, $method, $res, $why, %opt);
            $self->_transport_failure($method, $path, $why) unless $res;
            return $self->_response($method, $path, $res, %opt)
                unless $opt{legacy} && $res->code == 404;
            return $self->server_version_p->catch(sub { undef })->then(sub ($v) {
                $self->_removed($method, $path, $opt{legacy}) if $v && $v->major >= 30;
                return $self->_response($method, $path, $res, %opt);
            });
        });
    }

    method _transaction ($method, $path, %opt) {
        my $agent = $opt{bulk} ? $bulk_ua : $ua;
        my %headers = ('X-TYPESENSE-API-KEY' => $api_key, %{ $opt{headers} // {} });
        my @args = ("$url$path", \%headers);
        push @args, $opt{raw} if defined $opt{raw};
        push @args, json => $opt{json} if defined $opt{json};
        my $tx = $agent->build_tx($method, @args);
        if (my $on_read = $opt{on_read}) {
            my $res = $tx->res;
            $res->content->unsubscribe('read')->on(read => sub ($content, $bytes) {
                ## an error body is kept, so that its message can be read
                return $content->asset($content->asset->add_chunk($bytes)) if $res->is_error;
                $on_read->($bytes);
            });
        }
        return ($agent, $tx);
    }

    ## A request timeout is not retried: the server is there but slow, and
    ## asking again adds to its load and doubles the caller's wait.
    method _may_retry ($attempt, $method, $res, $why, %opt) {
        return 0 if $attempt >= ($opt{retries} // $retries);
        return 0 unless $opt{idempotent} || $method =~ /\A(?:GET|PUT|DELETE)\z/;
        return $res->code == 503 if $res;
        return $why !~ /(?:request|inactivity) timeout/i;
    }

    method _backoff ($attempt) { $retry_delay * 2 ** $attempt }

    method _transport_failure ($method, $path, $why) {
        $why ||= 'no response';
        $why =~ s/\s+\z//;
        $why =~ s/ at \S+ line \d+\.\z//;    ## our own line number says nothing
        Typesense::Client::Error->throw(
            message => $why, code => 0, endpoint => _endpoint($method, $path));
    }

    method _removed ($method, $path, $replacement) {
        Typesense::Client::Error->throw(
            message  => "this endpoint was removed in Typesense v30: use ->$replacement",
            code     => 404,
            endpoint => _endpoint($method, $path),
        );
    }

    ## Method and path, without the query string: it can be kilobytes long, and
    ## it carries what visitors typed into the search box straight into the logs.
    sub _endpoint ($method, $path) { $path =~ s/\?.*//s; "$method $path" }

    method _response ($method, $path, $res, %opt) {
        if ($res->is_error) {
            my $body = eval { $res->json };
            my $code = $res->code;
            my $msg  = (ref($body) eq 'HASH' ? $body->{message} : undef) // $res->message // 'error';
            ## A DELETE of something already gone achieved what it asked for.
            ## It returns a true value that says so: undef is what a failure
            ## returns in fail_open mode, and the two must not look the same.
            return { not_found => 1 }
                if $opt{ok_404}
                && ($code == 404
                    || ($code == 400 && defined $opt{not_found_400} && $msg eq $opt{not_found_400}));
            Typesense::Client::Error->throw(
                message  => $msg,
                code     => $code,
                endpoint => _endpoint($method, $path),
                body     => $body,
            );
        }

        return $res->body if $opt{raw_response};
        return {} unless length $res->body;
        ## A proxy's HTML page with a 200, for instance. Returning {} here made
        ## it look like a search that found nothing.
        return eval { $res->json } // Typesense::Client::Error->throw(
            message  => 'the response is not JSON',
            code     => $res->code,
            endpoint => _endpoint($method, $path),
        );
    }

    ## Path from its segments, each one escaped: a document id or a collection
    ## name with a slash, a space or a '#' would otherwise change the path.
    method _path (@segments) { join '', map { '/' . url_escape($_) } @segments }

    ## Query string with the keys SORTED: two equivalent calls produce the same
    ## URL, which is what makes the response cacheable upstream.
    method _qs ($params) {
        my $qs = Mojo::Parameters->new;
        my $p  = _params($params);
        $qs->append($_ => $p->{$_}) for sort keys %$p;
        return $qs->to_string;
    }

    ## Parameter values as Typesense reads them, the same in a query string as
    ## in a multi_search body:
    ## - booleans (\1, Mojo::JSON->true, a native one) are "true" or "false":
    ##   the server reads prefix=1 as false;
    ## - a list is joined with commas: sent as query_by=a&query_by=b only the
    ##   last one counted, and in a body the whole request was refused;
    ## - undefined values are left out;
    ## - anything else that is a reference is a mistake of the caller, and dies
    ##   naming the parameter, instead of travelling as "HASH(0x...)".
    sub _params ($params) {
        my %out;
        for my $k (keys %$params) {
            my $v = $params->{$k};
            next unless defined $v;
            $out{$k} = ref $v eq 'ARRAY' ? join ',', map { _scalar_param($k, $_) } @$v
                                          : _scalar_param($k, $v);
        }
        return \%out;
    }

    sub _scalar_param ($k, $v) {
        no warnings 'experimental::builtin';
        return '' unless defined $v;
        return $$v ? 'true' : 'false' if ref $v eq 'SCALAR' || ref $v eq 'JSON::PP::Boolean';
        return $v ? 'true' : 'false'  if builtin::is_bool($v);
        Typesense::Client::Error->throw(message =>
            "the parameter '$k' must be a string, a number, a boolean or a list of them, not "
            . (ref $v eq 'ARRAY' ? 'a list of lists' : 'a ' . ref($v) . ' reference'))
            if ref $v;
        return $v;
    }

    ## ---- health and diagnostics ------------------------------------------

    method health  { $self->request(GET => '/health') }
    method stats   { $self->request(GET => '/stats.json') }
    method metrics { $self->request(GET => '/metrics.json') }
    method debug   { $self->request(GET => '/debug') }

    ## The server version as a comparable object. Worth having: the analytics
    ## API in particular changed shape between server releases, so a caller
    ## that supports more than one Typesense needs to ask before it assumes.
    method server_version {
        my $debug = $self->debug or return undef;    ## fail_open
        return Typesense::Client::Version->new(version_string => $debug->{version} // '');
    }

    ## ---- search ----------------------------------------------------------

    ## %opt goes straight to request(). In practice that means headers, and in
    ## practice that means x-typesense-user-id: without it Typesense attributes
    ## analytics events by IP, and behind a proxy every visitor is one person.
    ##
    ## Past MAX_QUERY_STRING characters of query string (a filter_by with a long
    ## list of ids, typically) Typesense refuses the GET, so the same search
    ## goes as a POST through /multi_search and its single result comes back
    ## exactly as a GET would have returned it.
    method search ($collection, $params, %opt) {
        my $qs = $self->_qs($params);
        if (length $qs > MAX_QUERY_STRING) {
            my $r = $self->multi_search([ _long_search($collection, $params) ], {}, %opt);
            return $r ? $self->_sync(sub { $self->_single_result($r) }) : undef;
        }
        $self->request(GET => $self->_path(collections => $collection, documents => 'search')
                              . "?$qs", %opt);
    }

    sub _long_search ($collection, $params) { return { %$params, collection => $collection } }

    ## A one-search multi_search unwrapped: its error, which arrives inside a
    ## 200, is raised like any other.
    method _single_result ($r) {
        my $one = ref $r->{results} eq 'ARRAY' ? $r->{results}[0] : undef;
        return $one if ref $one eq 'HASH' && !defined $one->{error};
        $one = {} unless ref $one eq 'HASH';
        Typesense::Client::Error->throw(
            message => $one->{error} // 'no result', code => $one->{code} // 0,
            endpoint => 'POST /multi_search', body => $one);
    }

    ## Several searches in a single round trip.
    ##
    ## WARNING: the parameters in $common travel in the query string and
    ## OVERRIDE the per-search ones. A parameter that must differ between
    ## branches (drop_tokens_threshold is the usual case) has to go inside each
    ## element of $searches and NOT in $common, or it has no effect at all.
    ##
    ## union => 1 (Typesense v28+) merges the results of every search into one
    ## list. It goes in the body: the server ignores it in the query string.
    method multi_search ($searches, $common = {}, %opt) {
        my ($path, $body) = $self->_multi_search_args($searches, $common, delete $opt{union});
        $self->request(POST => $path, json => $body, idempotent => 1, %opt);
    }

    ## The searches are normalised like the query string (see _params): the
    ## body is where a long search() ends up too.
    method _multi_search_args ($searches, $common, $union) {
        my $qs = $self->_qs($common);
        return ('/multi_search' . ($qs ? "?$qs" : ''),
                { searches => [ map { _params($_) } @$searches ], ($union ? (union => \1) : ()) });
    }

    ## ---- operations ------------------------------------------------------

    ## POST /operations/snapshot. Upgrading to v30 needs one first: without it
    ## the server starts with no synonyms, overrides or analytics rules. It
    ## runs on the bulk agent, because a large catalogue takes a while.
    method snapshot ($snapshot_path) {
        $self->request(POST => '/operations/snapshot?' . $self->_qs({ snapshot_path => $snapshot_path }),
                       bulk => 1);
    }

    ## Typesense answers a multi_search with 200 even when some of the searches
    ## fail: the error travels INSIDE each result as {code, error}. This lists
    ## the failed ones, with their position, so the caller can tell "no hits"
    ## from "this search did not run":
    ##
    ##   my @failed = $ts->failed_searches($r);
    ##   fall_back() if @failed == @{ $r->{results} };
    method failed_searches ($result) {
        my $results = ref $result eq 'HASH' && ref $result->{results} eq 'ARRAY'
                    ? $result->{results} : [];
        return map  { { index => $_, code => $results->[$_]{code}, error => $results->[$_]{error} } }
               grep { ref $results->[$_] eq 'HASH' && defined $results->[$_]{error} }
               0 .. $#$results;
    }

    ## Non-blocking counterparts.
    method health_p  { $self->request_p(GET => '/health') }

    method stats_p   { $self->request_p(GET => '/stats.json') }

    method metrics_p { $self->request_p(GET => '/metrics.json') }

    method debug_p   { $self->request_p(GET => '/debug') }

    method search_p ($collection, $params, %opt) {
        my $qs = eval { $self->_qs($params) } // return Mojo::Promise->reject($@);
        if (length $qs > MAX_QUERY_STRING) {
            return $self->multi_search_p([ _long_search($collection, $params) ], {}, %opt)
                        ->then(sub ($r) { $self->_single_result($r) });
        }
        $self->request_p(GET => $self->_path(collections => $collection, documents => 'search')
                                . "?$qs", %opt);
    }

    method multi_search_p ($searches, $common = {}, %opt) {
        my ($path, $body);
        eval { ($path, $body) = $self->_multi_search_args($searches, $common, delete $opt{union}); 1 }
            or return Mojo::Promise->reject($@);
        $self->request_p(POST => $path, json => $body, idempotent => 1, %opt);
    }

    method snapshot_p ($snapshot_path) {
        $self->request_p(POST => '/operations/snapshot?' . $self->_qs({ snapshot_path => $snapshot_path }),
                         bulk => 1);
    }

    method server_version_p {
        return $self->debug_p->then(sub ($debug) {
            return Typesense::Client::Version->new(version_string => $debug->{version} // '');
        });
    }

}

1;

__END__

=head1 NAME

Typesense::Client - Perl client for the Typesense search engine

=head1 SYNOPSIS

    use Typesense::Client;

    my $ts = Typesense::Client->new(
        url     => 'http://localhost:8108',
        api_key => $ENV{TYPESENSE_API_KEY},
    );

    $ts->collections->create({
        name   => 'products',
        fields => [
            { name => 'name',  type => 'string' },
            { name => 'brand', type => 'string', facet => \1 },   # JSON boolean
            { name => 'price', type => 'float'  },
        ],
        default_sorting_field => 'price',
    });

    $ts->documents->import_docs('products', \@docs);       # JSONL bulk load

    my $r = $ts->search('products', {
        q        => 'aple',                                # typo tolerated
        query_by => 'name,brand',
        filter_by => 'price:[100..500]',
    });
    say $r->{found};

=head1 DESCRIPTION

A complete, dependency-light client for L<Typesense|https://typesense.org>.
It covers collections, documents (including JSONL bulk import and export),
aliases, single, federated and union search, synonyms and synonym sets,
curation overrides and curation sets, the analytics API, scoped API keys and
snapshots.

=head2 Supported server versions

Tested against Typesense B<27.1, 28.0, 29.0 and 30.2> (C<./dev/test.sh matrix>
runs the live suite against each). Everything works the same on all of them,
except what v30 changed:

=over 4

=item * Synonyms and overrides moved from each collection to named sets:
L<Typesense::Client::SynonymSets> and L<Typesense::Client::CurationSets>, v30
only. L<Typesense::Client::Synonyms> and L<Typesense::Client::Overrides> are for
v29 and earlier; on v30 every call fails with an error that names the
replacement (a delete does not report "not found": it was not deleted).

=item * Analytics rules have a new format (C<type>, C<collection>,
C<event_type> and C<params.destination_collection> at the top), and v30 lists
them as an array. See L<Typesense::Client::Analytics>.

=item * API keys need the new actions (C<synonym_sets:*>, C<curation_sets:*>),
and the search parameter C<override_tags> is now C<curation_tags>.

=back

L</server_version> tells which one you are talking to:
C<< $ts->server_version->major >= 30 >>.

The client is a thin layer over the REST API: it builds requests, applies the
API key, decodes JSON and turns failures into exceptions. It does not model
schemas or validate documents - Typesense does that, and its error messages are
good.

=head2 Relationship to Search::Typesense

L<Search::Typesense> is an earlier and independent client, last released in
2021 against Typesense 0.19 and marked as alpha by its author. It covers
collections and documents. This distribution exists because several parts of
the API that production deployments depend on had no Perl binding at all:
C<multi_search>, aliases (which is how you reindex without downtime), synonyms,
curation overrides, the analytics API, and scoped keys. It also differs in two
design decisions: errors are exception objects rather than return values, and
L</fail_open> is offered for callers that must degrade instead of die.

If C<Search::Typesense> covers what you need, there is no reason to switch.

=head1 ASYNCHRONOUS API

Every network operation has a C<_p> counterpart returning a Mojo::Promise.
For example:

    $ts->search_p('products', { q => 'mixer', query_by => 'name' })
       ->then(sub ($result) { say $result->{found} })
       ->catch(sub ($error) { warn "$error" })->wait;

In an existing event loop, return or compose the promise instead of waiting.

A failed promise is always B<rejected>, with its own
L<Typesense::Client::Error>: C<fail_open> and L</last_error> belong to the
blocking methods. With several requests in flight a shared C<last_error> could
hold the error of another one. To degrade instead of failing, do it in
C<catch>:

    $ts->search_p('products', \%params)->catch(sub ($err) { search_sql_p(...) });

Bulk import sends its batches one after another. Encoding and decoding JSON is
still synchronous, and so is deriving a scoped key, which makes no request.

=head1 CONSTRUCTOR

    my $ts = Typesense::Client->new(url => ..., api_key => ..., %options);

=over 4

=item * C<url> (required)

Base URL of the server, e.g. C<http://localhost:8108>. A trailing slash is
stripped.

=item * C<api_key> (required)

Sent as the C<X-TYPESENSE-API-KEY> header on every request.

=item * C<connect_timeout>, C<request_timeout>

Seconds, for ordinary requests. Default C<0.3> and C<1.5> - deliberately short,
because a search that misses those deadlines is no longer useful for rendering
a page. Raise them for interactive administration.

=item * C<bulk_timeout>

Seconds, for import, export and snapshot. Default C<120>.

=item * C<retries>, C<retry_delay>

How many more times to try after a failed connection or an HTTP 503 (what
Typesense answers while it starts or lags), and the seconds before the first
retry; each further wait is double the one before. Default C<0> - no retries -
and C<0.1>.

Only requests that can be repeated without harm are retried: every GET, PUT and
DELETE, searches, and import batches in which every document has an C<id> and
the action is not C<create>. A request that B<timed out> is never retried. Both
the constructor and any call that takes C<%opt> through to L</request> accept
C<retries>, so a client can retry its imports and not its searches.

=item * C<fail_open>

When true, failures of the blocking methods return C<undef> and leave the exception in L</last_error>
instead of dying. See L</ERROR HANDLING>.

=item * C<ua>, C<bulk_ua>

Supply your own L<Mojo::UserAgent> instances. Mostly useful in tests, where
sharing C<< Mojo::IOLoop->singleton >> with an in-process server matters.

=back

Any other argument is an error. A misspelt option dies at construction instead
of being accepted and ignored, which would leave the default in place without
a word.

=head1 JSON BOOLEANS

Typesense validates types strictly, and Perl has no native boolean to hand it.
A schema flag written as C<< facet => 1 >> reaches the server as the number
C<1> and is rejected:

    400 The `facet` property of the field `brand` should be a boolean.

Use a reference to a scalar, which L<Mojo::JSON> encodes as a JSON boolean:

    { name => 'brand', type => 'string', facet => \1 }   # true
    { name => 'brand', type => 'string', facet => \0 }   # false

The same applies to every other boolean the API takes - C<optional>, C<index>,
C<sort>, C<infix>, C<store>, C<enable_nested_fields>, C<expand_query> - and to
booleans inside documents you index. This client passes your data through
untouched by design, so the conversion is yours to make.

Search parameters travel in the query string, where Typesense only understands
C<true> and C<false> - it reads C<prefix=1> as B<false>. C<\1>, C<\0>,
C<< Mojo::JSON->true >> and Perl's own booleans (the result of C<==> or C<!>)
are converted there; the plain numbers C<1> and C<0> are not, because nothing
tells them apart from a numeric parameter:

    $ts->search('products', { q => 'lap', query_by => 'name', prefix => \1 });

=head1 SEARCH PARAMETERS

Search parameters - in L</search>, in each search and in C<%common> of
L</multi_search> - are written as Typesense reads them, in the query string
and in the body alike:

=over 4

=item * a B<list> is joined with commas, so C<< query_by => [qw(name brand)] >>
is C<name,brand>. Without it Typesense used only the last field of a GET,
silently, and refused a multi_search with the list in it;

=item * B<booleans> become C<true> or C<false> (see L</JSON BOOLEANS>);

=item * an B<undefined> value is left out;

=item * any other B<reference> - a hash, a list of lists - dies before the
request is made, naming the parameter, also with C<fail_open>: it is a mistake
in the calling code, not an engine that is down. The C<_p> methods reject.

=back

This is the conversion the official Python and Ruby clients make.

=head1 ERROR HANDLING

By default any transport or HTTP failure throws a
L<Typesense::Client::Error>, which stringifies to a full message:

    my $r = eval { $ts->search('products', { q => 'x', query_by => 'name' }) };
    if (my $err = $@) {
        die $err unless ref $err;
        warn "search failed: $err";
    }

With C<< fail_open => 1 >> nothing is thrown; the call returns C<undef> and the
error object is available afterwards:

    my $ts = Typesense::Client->new(..., fail_open => 1);
    my $r  = $ts->search('products', { q => 'x', query_by => 'name' })
        or fall_back_to_sql($ts->last_error);

That mode exists for the search path of a public site, where the right answer
to "the engine is down" is to serve something else, not to return a 500.

A successful status whose body is not JSON - a login or maintenance page put
there by a proxy - is an error too, and not an empty result.

=head1 METHODS

=head2 collections, documents, aliases, synonyms, overrides, analytics, keys, synonym_sets, curation_sets

Resource accessors. Each returns a delegate object, created on first use:
L<Typesense::Client::Collections>, L<Typesense::Client::Documents>,
L<Typesense::Client::Aliases>, L<Typesense::Client::Synonyms>,
L<Typesense::Client::Overrides>, L<Typesense::Client::Analytics>,
L<Typesense::Client::Keys>, and for v30 L<Typesense::Client::SynonymSets> and
L<Typesense::Client::CurationSets>.

=head2 search

    my $r = $ts->search($collection, \%params, %opt);

C<GET /collections/{name}/documents/search>. C<%params> is passed through
unchanged, so every search parameter Typesense supports is available.

Typesense refuses a GET whose query string is longer than 4,000 characters - a
C<filter_by> with a long list of ids gets there quickly. Past that length the
same search is sent as a C<POST /multi_search> with one search in it, and its
result is returned exactly as the GET would have returned it; an error inside
that result is raised like any other. Query
string keys are sorted, so equivalent calls produce byte-identical URLs - which
is what makes the response cacheable upstream.

C<%opt> goes to L</request>, which in practice means C<headers>:

    $ts->search('products', { q => 'laptop', query_by => 'name' },
                headers => { 'x-typesense-user-id' => $session_id });

That header is what makes the analytics API attribute events to a person.
Without it Typesense aggregates by IP address, and behind a reverse proxy that
is a single visitor for the whole site. Pass the same identifier here that you
pass as C<user_id> to L<Typesense::Client::Analytics/event>.

=head2 multi_search

    my $r = $ts->multi_search(\@searches, \%common, %opt);
    my $u = $ts->multi_search(\@searches, \%common, union => 1);

C<POST /multi_search>. Runs several searches in one round trip.

With C<< union => 1 >> (Typesense v28+) the server merges every search into a
single result - one C<hits> list, no C<results> - instead of one result per
search. It travels in the request body; the server ignores it in the query
string, which is why it is an option and not a member of C<%common>.

B<Important:> C<%common> travels in the query string, and Typesense lets those
values B<override> the per-search ones in the body. A parameter that must differ
between branches - C<drop_tokens_threshold> is the usual one - has to be set
inside each element of C<@searches> and kept out of C<%common>, or it silently
has no effect.

B<Also important:> the response is HTTP 200 even when some of the searches
fail. Each failed one carries C<code> and C<error> inside its result, and looks
like a search with no hits unless you check. Use L</failed_searches>.

=head2 failed_searches

    my @failed = $ts->failed_searches($r);
    # ( { index => 1, code => 404, error => 'Could not find a field named ...' } )

    fall_back_to_sql() if @failed == @{ $r->{results} };

Lists the searches of a L</multi_search> result that did not run, with their
position in C<@searches>. Makes no request. An empty list means every search
ran; an C<undef> result (a failure in C<fail_open> mode) also gives an empty
list, so check that first.

=head2 snapshot

    $ts->snapshot('/data/snapshots/before-v30');

C<POST /operations/snapshot?snapshot_path=...>, on the long-timeout agent. The
path is on the server's disk. Taking one is the first step of
L</UPGRADING TO TYPESENSE V30>.

=head2 health, stats, metrics, debug

C</health>, C</stats.json>, C</metrics.json> and C</debug>.

=head2 server_version

    my $v = $ts->server_version;
    if ( $v->is_at_least('28.0') ) { ... }

C<GET /debug>, wrapped in a L<Typesense::Client::Version> object that
stringifies to the version and compares properly. Returns C<undef> in
C<fail_open> mode when the server cannot be reached.

=head2 request

    my $data = $ts->request($method, $path, %opt);

The low-level escape hatch, for endpoints this module does not wrap yet.
C<%opt> accepts C<json> (body to encode), C<raw> (body sent verbatim, for
JSONL), C<bulk> (use the long-timeout agent), C<raw_response> (return the
undecoded body), C<ok_404> (treat 404 as success, see
L</DELETING WHAT IS NOT THERE>), C<retries> (for this call only),
C<idempotent> (this POST or PATCH may be retried), C<on_read> (a callback for
each chunk of a successful body, which is then not kept; use it with
C<raw_response>) and C<headers> (a hash reference of extra request headers).

Your headers are merged after the API key, so they win. That is what lets a
single client send a per-request key - a scoped key derived for one customer,
say - without building a second client for every tenant:

    $ts->search('products', \%params,
                headers => { 'X-TYPESENSE-API-KEY' => $scoped_key });

=head2 last_error

The L<Typesense::Client::Error> from the most recent failed call, or C<undef>.
Its C<endpoint> is the method and path without the query string, so neither
kilobytes of filter nor what visitors typed ends up in a log line.
Reset at the start of every request. Chiefly for C<fail_open> mode.

=head2 url, fail_open

Read-only accessors for the corresponding constructor arguments. So are
C<connect_timeout>, C<request_timeout>, C<bulk_timeout>, C<retries> and
C<retry_delay>.

=head1 UPGRADING TO TYPESENSE V30

v30 migrates synonyms, overrides and analytics rules to its new resources on
first start - B<but only from a snapshot>. Started over a data directory with
no recent snapshot, the server comes up with documents intact and B<no
synonyms, no overrides and no analytics rules>, and says nothing. This was
reproduced going from 28.0 to 30.2: a search that matched through a synonym
went from one result to none. With a snapshot taken first, everything arrives:
synonyms in C<{collection}_synonyms_index>, overrides in
C<{collection}_curations_index>, rules in the new format.

A safe order, tested on a single node from 28.0 to 30.2 and back to 29.0:

=over 4

=item 1. Change the code first: L<Typesense::Client::SynonymSets>,
L<Typesense::Client::CurationSets> and the v30 rule format, chosen by
L</server_version> so it runs on both versions. Re-create API keys that use
C<synonyms:*> or C<overrides:*> actions.

=item 2. Export the synonyms, overrides and rules of every collection to JSON
as an independent copy, and note C<num_documents> per collection.

=item 3. Rehearse on a copy of the data: start 30.2 on it and check the sets,
the rules and a handful of searches that depend on synonyms.

=item 4. C<< $ts->snapshot($path) >>, then stop the server and copy its data
directory: that copy is the way back.

=item 5. Start 30.2 on the same data directory with the same flags (the
analytics ones included). In a cluster: followers one at a time, waiting for
C</health>, the leader last.

=item 6. Check C<< $ts->server_version >>, the document counts,
C<< $ts->synonym_sets->list >>, C<< $ts->curation_sets->list >> and
C<< $ts->analytics->rules >>.

=item 7. Freeze changes to synonyms, curation and rules while you watch it:
anything edited on v30 is lost if you go back.

=item 8. Going back: start the previous version on the copy from step 4. From
30.2 to 29.0 the original synonyms, overrides and rules return; v30 edits do
not. Typesense supports downgrading to any version above v27.

=back

See the v30.0 release notes,
L<https://github.com/typesense/typesense/releases/tag/v30.0>.

=head1 DELETING WHAT IS NOT THERE

Every C<delete> (and C<drop>, C<delete_rule>) treats a 404 as success: the
thing is gone, which is what was asked for. It returns
C<< { not_found => 1 } >>, a true value, so that it cannot be mistaken for the
C<undef> a real failure returns in C<fail_open> mode:

    my $r = $ts->documents->delete('products', $id)
        or die "delete failed: " . $ts->last_error;
    say 'was not there' if $r->{not_found};

A delete that did find something returns what Typesense returns, normally the
deleted object.

v30 answers a delete of a missing analytics rule with 400 "Rule not found"
rather than 404; that is reported as C<< { not_found => 1 } >> too.

=head1 PATHS

Collection names, document ids, alias names and the like are escaped as path
segments, so an id such as C<sku/12 #3> addresses that document and not some
other path.

=head1 SEE ALSO

L<https://typesense.org/docs/> - the API reference this module follows.

L<Search::Typesense> - the earlier Perl client; see L</Relationship to Search::Typesense>.

=head1 AUTHOR

SeHarrys

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by SeHarrys.

This is free software; you can redistribute it and/or modify it under the terms
of the Artistic License 2.0.

=cut
