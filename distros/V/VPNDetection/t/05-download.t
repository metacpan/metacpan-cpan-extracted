use strict;
use warnings;

use lib 't/lib';

use File::Temp ();
use Mojo::IOLoop;
use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# The dataset transfers: the redirect, what the second request carries, and the
# ways a transfer can end badly.

my $DATASET = 'x' x 4096;

# A test origin that answers the download endpoint with a 302 and then serves the
# dataset from a second path, which is how the real API works. $storage decides
# what that second request gets.
sub origin_for {
    my ($storage) = @_;
    return VPNDetectionTest::Origin->new(sub {
        my ($c, $o) = @_;
        if ($c->req->url->path->to_string eq '/api/v1/database/download') {
            $c->res->headers->location($o->url . '/dataset');
            return $c->rendered(302);
        }
        $storage->($c);
    });
}

sub whole_dataset {
    my ($c) = @_;
    $c->res->headers->content_type('application/octet-stream');
    $c->render(data => $DATASET);
}

sub temp_path {
    my $dir = File::Temp->newdir;
    return ($dir, $dir->dirname . '/cdn_ip_v1.csv.gz');
}

subtest 'a dataset is streamed to a path and lands whole' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url, api_key => 'secret-key')->database;

    my $written = $db->download('cdn_ip_v1', 'csvgz', $path);

    is($written, length $DATASET, 'the byte count is reported');
    is(-s $path, length $DATASET, 'and the file on disk is that long');
    ok(!-e "$path.part", 'the .part file did not outlive a successful transfer');
    open my $fh, '<', $path or die $!;
    binmode $fh;
    is(do { local $/; <$fh> }, $DATASET, 'the bytes are the dataset');
    is_deeply([$origin->paths], ['/api/v1/database/download', '/dataset'],
        'the link was fetched, then the file');
};

subtest 'the presigned request carries no credential and no encoding preference' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    VPNDetection->new(base_url => $origin->url, api_key => 'secret-key')
        ->database->download('cdn_ip_v1', 'csvgz', $path);

    my ($api, $storage) = $origin->requests;
    is($api->{headers}{Authorization}, 'Bearer secret-key', 'the API call is authenticated');
    # Mojo::UserAgent strips Authorization when it follows a redirect ITSELF
    # (Transactor::redirect removes it along with Cookie, Host and Referer), but
    # this client never follows one: the transfer is a request of its own, so
    # leaving the key off is this library's job rather than the framework's.
    ok(!exists $storage->{headers}{Authorization},
        'and the object storage request carries no Authorization');
    ok(!exists $storage->{headers}{'X-Api-Key'}, 'nor an X-Api-Key');
    is_deeply($storage->{query}, {}, 'nor an apikey query parameter');

    # Mojo::UserAgent asks for gzip on every request it builds. A dataset file is
    # already compressed, so the only thing that would buy is a Content-Length
    # counting bytes that never reach the sink, and that length is the only
    # evidence a transfer arrived whole.
    is($api->{headers}{'Accept-Encoding'}, 'gzip', 'a JSON call still negotiates compression');
    ok(!exists $storage->{headers}{'Accept-Encoding'}, 'a transfer does not');
};

subtest 'the bytes variant agrees with the streamed copy' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url)->database;

    my $streamed = $db->download('cdn_ip_v1', 'csvgz', $path);
    my $bytes = $db->download_bytes('cdn_ip_v1', 'csvgz');

    is(length $bytes, $streamed, 'the same length');
    open my $fh, '<', $path or die $!;
    binmode $fh;
    is($bytes, do { local $/; <$fh> }, 'and the same bytes');
};

subtest 'the link is for the live build unless a build is given' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url)->database;

    $db->download_url('cdn_ip_v1', 'csvgz');
    $db->download_url('cdn_ip_v1', 'csvgz', build => '20261105.0t53s5');
    $db->download('cdn_ip_v1', 'csvgz', $path, build => '20261105.0t53s5');
    $db->download_bytes('cdn_ip_v1', 'csvgz', build => '20261105.0t53s5');

    my @minted = grep { $_->{path} eq '/api/v1/database/download' } $origin->requests;
    is_deeply([map { $_->{query} } @minted], [
        { id => 'cdn_ip_v1', format => 'csvgz' },
        ({ id => 'cdn_ip_v1', format => 'csvgz', build => '20261105.0t53s5' }) x 3,
    ], 'each call asks for the build it was given, and none without one');
};

subtest 'a build no longer kept is a bad_request with its 410, sent once' => sub {
    # A pruned build is gone for good, so asking again cannot help.
    my $origin = VPNDetectionTest::Origin->new(sub {
        my ($c) = @_;
        $c->render(status => 410, json => { rc => 'BUILD_GONE' });
    });
    my $db = VPNDetection->new(base_url => $origin->url, retries => 3)->database;

    my $bytes = eval { $db->download_bytes('cdn_ip_v1', 'csvgz', build => '20261029.abc123') };

    ok(!defined $bytes, 'nothing was downloaded');
    isa_ok($@, 'VPNDetection::Error', 'it failed with');
    is($@->kind, 'bad_request', 'a bad_request');
    is($@->status, 410, 'carrying the 410');
    is_deeply([$origin->paths], ['/api/v1/database/download'], 'asked for once');
};

subtest 'a truncated transfer fails loudly and leaves nothing behind' => sub {
    # Announces the whole dataset, sends a third of it, then hangs up. Nothing in
    # the protocol distinguishes that from a complete body except the length that
    # was promised: before 9.54 Mojo only synthesizes `Premature connection close`
    # when no status was parsed, so a client that does not check writes a short
    # file and reports success. From 9.54 it rejects, and the message must still
    # say how far the body got.
    my $origin = origin_for(sub {
        my ($c) = @_;
        $c->res->headers->content_type('application/octet-stream');
        $c->res->headers->content_length(length $DATASET);
        $c->write(substr($DATASET, 0, 1365) => sub { shift->finish });
    });
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url, timeout => 5)->database;

    my $written = eval { $db->download('cdn_ip_v1', 'csvgz', $path) };

    ok(!defined $written, 'the transfer did not report success');
    isa_ok($@, 'VPNDetection::Error', 'it failed with');
    like($@->message, qr/ended after 1365 of 4096 bytes/, 'and says how short it stopped');
    ok(!-e $path, 'no short file reads as a whole dataset');
    ok(!-e "$path.part", 'and no partial file survives either');
    # Retries are budgeted for the part before any byte reaches the caller.
    # Repeating a transfer whose bytes were already written would append a second
    # copy to them, and a doubled file passes every length check there is.
    is(scalar(grep { $_ eq '/dataset' } $origin->paths), 1, 'a half-written body was not fetched again');
};

subtest 'object storage failing before the first byte is retried, and the file holds one copy' => sub {
    my $attempts = 0;
    my $origin = origin_for(sub {
        my ($c) = @_;
        return $c->render(text => 'SlowDown', status => 503) if $attempts++ < 1;
        whole_dataset($c);
    });
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url, retries => 2)->database;

    my $written = eval { $db->download('cdn_ip_v1', 'csvgz', $path) };

    is(scalar(grep { $_ eq '/dataset' } $origin->paths), 2, 'the 503 was retried');
    is($written, length $DATASET, 'the transfer then succeeded');
    is(-s $path, length $DATASET, 'with exactly one copy on disk');
};

subtest 'a dataset the organization does not license is refused once' => sub {
    my $origin = VPNDetectionTest::Origin->new(sub {
        shift->render(json => { rc => 'NOT_LICENSED' }, status => 403);
    });
    my $db = VPNDetection->new(base_url => $origin->url, api_key => 'k', retries => 3)->database;
    my ($dir, $path) = temp_path();

    for my $call (
        ['download', sub { $db->download('hosting_ip_v1', 'csvgz', $path) }],
        ['download_bytes', sub { $db->download_bytes('hosting_ip_v1', 'csvgz') }],
    ) {
        my ($name, $run) = @$call;
        $origin->reset;
        my $got = eval { $run->() };
        ok(!defined $got, "$name failed");
        is($@->kind, 'forbidden', "$name: classified as forbidden");
        is($@->status, 403, "$name: carries the status");
        # The API says WHICH refusal this is, under `rc`. Falling back to the
        # status means the envelope went unread.
        is($@->message, 'NOT_LICENSED', "$name: carries the API's rc");
        is($@->retryable, 0, "$name: a license refusal is not worth retrying");
        is($origin->count, 1, "$name: and was asked exactly once");
    }
    ok(!-e "$path.part", 'a refused download leaves no partial file');
};

subtest 'object storage refusing the link is reported as such' => sub {
    my $origin = origin_for(sub {
        shift->render(text => 'AccessDenied', status => 403);
    });
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url)->database;

    my $written = eval { $db->download('cdn_ip_v1', 'csvgz', $path) };

    ok(!defined $written, 'the transfer failed');
    like($@->message, qr/object storage refused the download link with status 403/,
        'and names where the refusal came from');
    is(scalar(grep { $_ eq '/dataset' } $origin->paths), 1, 'a refusal is not retried');
    ok(!-e "$path.part", 'leaving no partial file');
};

subtest 'no response size cap applies to a dataset' => sub {
    # Mojo aborts a response past max_message_size, counting every byte it parses
    # whether or not it keeps any of them. 2 GiB by default, but
    # MOJO_MAX_MESSAGE_SIZE in the ENVIRONMENT lowers it for every response in
    # the process, exactly as MOJO_MAX_REDIRECTS does for redirects, so a
    # transfer that does not set its own limit is at the mercy of a machine we do
    # not own. One kilobyte here stands in for a 2 GiB dataset.
    local $ENV{MOJO_MAX_MESSAGE_SIZE} = 1024;
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();

    my $written = VPNDetection->new(base_url => $origin->url)
        ->database->download('cdn_ip_v1', 'csvgz', $path);

    is($written, length $DATASET, 'a dataset four times the cap still arrived');
    is(-s $path, length $DATASET, 'and reached the disk');
};

subtest 'a transfer outlives the per-request timeout that bounds a lookup' => sub {
    my $megabytes = 24;
    my $origin = origin_for(sub {
        my ($c) = @_;
        $c->res->headers->content_type('application/octet-stream');
        $c->res->headers->content_length($megabytes * 1024 * 1024);
        my $left = $megabytes;
        my $write;
        $write = sub {
            my $writer = shift;
            return $writer->finish unless $left--;
            $writer->write('y' x (1024 * 1024) => sub { $write->(shift) });
        };
        $c->write('' => sub { $write->(shift) });
    });
    my ($dir, $path) = temp_path();
    # One second per request, against a body that takes longer than that to
    # arrive. request_timeout bounds the whole response and Mojo has no
    # per-transaction form of it, so without lifting it a dataset is cut off at
    # whatever bound suits a lookup.
    my $client = VPNDetection->new(base_url => $origin->url, timeout => 1);

    my $written = $client->database->download('cdn_ip_v1', 'csvgz', $path);

    is($written, $megabytes * 1024 * 1024, "all ${megabytes} MiB arrived");
    is(-s $path, $megabytes * 1024 * 1024, 'and reached the disk');
};

subtest 'the per-request timeout is restored after a transfer' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    my $ua = Mojo::UserAgent->new;
    my $client = VPNDetection->new(base_url => $origin->url, timeout => 7, ua => $ua);

    $client->database->download('cdn_ip_v1', 'csvgz', $path);

    is($ua->request_timeout, 7, 'the agent is left as the caller configured it');
};

subtest 'an unwritable destination costs no request' => sub {
    my $origin = origin_for(\&whole_dataset);
    my $db = VPNDetection->new(base_url => $origin->url)->database;

    eval { $db->download('cdn_ip_v1', 'csvgz', '/nonexistent-directory/cdn_ip_v1.csv.gz') };

    like($@, qr/cannot open/, 'the destination is refused up front');
    is($origin->count, 0, 'so no quota was spent finding out');
};

# A disk that fills part way fails inside Mojo's read handler, whose die the
# reactor only warned about: the transfer then ended, late, as a network error
# that did not name the disk.
subtest 'a write that fails part way fails the call with its reason' => sub {
    plan skip_all => 'needs /dev/full' unless -c '/dev/full';
    my $piece = 'x' x (1024 * 1024);
    for my $framing ('sized', 'chunked') {
        my $origin = origin_for(sub {
            my ($c) = @_;
            return $c->render(data => $piece x 4) if $framing eq 'sized';
            my $left = 4;
            my $write;
            $write = sub {
                my $writer = shift;
                return $writer->finish unless $left--;
                $writer->write_chunk($piece => sub { $write->(shift) });
            };
            $write->($c);
        });
        my ($dir, $path) = temp_path();
        symlink '/dev/full', "$path.part" or die "could not link to /dev/full: $!";
        my $db = VPNDetection->new(base_url => $origin->url)->database;

        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my ($outcome, $error) = ('still waiting after 5 seconds', '');
        my $guard = Mojo::IOLoop->timer(5 => sub { Mojo::IOLoop->stop });
        $db->download_p('cdn_ip_v1', 'csvgz', $path)->then(
            sub { $outcome = 'succeeded' },
            sub { ($outcome, $error) = ('failed', shift) },
        )->finally(sub { Mojo::IOLoop->stop });
        Mojo::IOLoop->start;
        Mojo::IOLoop->remove($guard);

        is($outcome, 'failed', "$framing: the call fails");
        is(ref $error, 'VPNDetection::Error', "$framing: with the library's error");
        is(ref $error && $error->kind, 'network', "$framing: of the kind a broken transfer is");
        like("$error", qr/\Acould not write the dataset to \Q$path\E\.part: /, "$framing: saying why");
        is($origin->count, 2, "$framing: nothing is asked again once a byte has arrived");
        ok(!-l "$path.part" && !-e $path, "$framing: nothing is left behind");
        is_deeply(\@warnings, [], "$framing: and nothing is only warned about");
    }
};

# The write can succeed and the file still be lost: a small dataset sits in
# perl's buffer until the close, and the rename comes after that.
subtest 'a close or a rename that fails is the library\'s error too' => sub {
    my $origin = origin_for(\&whole_dataset);
    my $db = VPNDetection->new(base_url => $origin->url)->database;

    for my $case (
        ['close', qr/could not write the dataset to %s\.part: /, sub {
            symlink '/dev/full', "$_[0].part" or die "could not link to /dev/full: $!";
        }],
        ['rename', qr/could not move the dataset into place at %s: /, sub {
            mkdir $_[0] or die "could not make $_[0]: $!";
        }],
    ) {
        my ($step, $says, $arrange) = @$case;
        SKIP: {
            skip 'needs /dev/full', 5 if $step eq 'close' && !-c '/dev/full';
            my ($dir, $path) = temp_path();
            $arrange->($path);

            my $written = eval { $db->download('cdn_ip_v1', 'csvgz', $path) };
            my $error = $@;

            ok(!defined $written, "$step: the call fails");
            is(ref $error, 'VPNDetection::Error', "$step: with the library's error");
            is(ref $error && $error->kind, 'network', "$step: of the kind a failed write is");
            my $pattern = sprintf $says, quotemeta $path;
            like("$error", qr/\A${pattern}[^\n]*\z/, "$step: saying why");
            ok(!-e "$path.part" && !-l "$path.part" && !-f $path, "$step: no file is left behind");
        }
    }
};

# A 204 has no file in it and says nothing of the caller's request, so it is the
# server failing: retried, as an answer that cannot be read is.
subtest 'a 204 from object storage is a retried server_error' => sub {
    my $empty = 1;
    my $origin = origin_for(sub {
        my ($c) = @_;
        return $c->rendered(204) if $empty-- > 0;
        whole_dataset($c);
    });
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url, retries => 1)->database;

    my $written = eval { $db->download('cdn_ip_v1', 'csvgz', $path) };
    is($written, length $DATASET, 'the retry brought the file');
    is(scalar(grep { $_ eq '/dataset' } $origin->paths), 2, 'the 204 was asked again');

    $origin->reset;
    $empty = 1_000;
    my $bytes = eval { $db->download_bytes('cdn_ip_v1', 'csvgz') };
    my $error = $@;
    ok(!defined $bytes, 'a 204 every time is no empty file');
    is(ref $error && $error->kind, 'server_error', 'but a server_error');
    is(ref $error && $error->status, 204, 'with its status');
    is(scalar(grep { $_ eq '/dataset' } $origin->paths), 2, 'once the retry is spent');
};

# The link is fetched as served, so anything but a whole URL reached Mojo as a
# path of an application there is none of. The query is the link's signature,
# which the message must not repeat.
subtest 'a Location that is no http or https URL is refused in the library\'s words' => sub {
    my $location;
    my $origin = VPNDetectionTest::Origin->new(sub {
        my ($c) = @_;
        $c->res->headers->location($location);
        $c->rendered(302);
    });
    my $db = VPNDetection->new(base_url => $origin->url, retries => 0)->database;

    for my $link ('/bucket/file', '//127.0.0.1:1/file', 'ftp://127.0.0.1/file', 'http:file', 'file',
        'http+unix://%2Ftmp%2Fx.sock/file', 'http://127.0.0.1:65537/file')
    {
        $location = "$link?X-Amz-Signature=5ecr3t51gnature";
        for my $call (qw(download_url download_bytes)) {
            my $got = eval { $db->$call('cdn_ip_v1', 'csvgz') };
            my $error = $@;
            ok(!defined $got, "$call, $link: the call fails");
            is(ref $error && $error->kind, 'server_error', "$call, $link: as the server's failure");
            is(ref $error && $error->status, 302, "$call, $link: with its status");
            is("$error", 'the API redirected to a Location that is not an http or https URL',
                "$call, $link: naming the cause and not the link");
        }
    }
};

subtest 'the promise forms transfer too' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url)->database;

    my ($written, $bytes);
    $db->download_p('cdn_ip_v1', 'csvgz', $path)
        ->then(sub { $written = shift; $db->download_bytes_p('cdn_ip_v1', 'csvgz') })
        ->then(sub { $bytes = shift })
        ->wait;

    is($written, length $DATASET, 'download_p resolves with the byte count');
    is($bytes, $DATASET, 'download_bytes_p resolves with the bytes');
};

subtest 'a transfer refuses arguments it cannot use' => sub {
    my $db = VPNDetection->new->database;

    eval { $db->download('cdn_ip_v1', 'csvgz') };
    like($@, qr/expected a destination path/, 'download needs somewhere to write');
    eval { $db->download('', 'csvgz', '/tmp/x') };
    like($@, qr/expected a dataset ID/, 'and a dataset ID');
    eval { $db->download_bytes('cdn_ip_v1') };
    like($@, qr/expected a format/, 'download_bytes needs a format');
    eval { $db->download_bytes('cdn_ip_v1', 'csvgz', retres => 1) };
    like($@, qr/unknown option/, 'and refuses a typo rather than ignoring it');
};

subtest 'an unpublished format is refused before the network' => sub {
    my $origin = origin_for(\&whole_dataset);
    my ($dir, $path) = temp_path();
    my $db = VPNDetection->new(base_url => $origin->url, api_key => 'k')->database;

    is_deeply([VPNDetection::Database::FORMATS], ['csvgz', 'mmdb'], 'the published formats are exported');
    for my $format ('zip', 'MMDB', 'csv.gz') {
        for my $call (
            [checksums => sub { $db->checksums('cdn_ip_v1', $format) }],
            [download_url => sub { $db->download_url('cdn_ip_v1', $format) }],
            [download => sub { $db->download('cdn_ip_v1', $format, $path) }],
            [download_bytes => sub { $db->download_bytes('cdn_ip_v1', $format) }],
        ) {
            eval { $call->[1]->() };
            like($@, qr/'\Q$format\E' is not a published format; expected one of csvgz, mmdb/,
                "$call->[0] refuses '$format', naming what it takes");
        }
    }
    is($origin->count, 0, 'and not one request was spent finding out');
    ok(!-e "$path.part", 'nor was a .part file left behind');

    $db->download_url('cdn_ip_v1', $_) for VPNDetection::Database::FORMATS;
    is($origin->count, 2, 'while every published format still reaches the API');
};

done_testing();
