use v5.36;
use utf8;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::More;
use TestMockUA qw(ok_res json_res err_res);
use P2P::qBittorrent;
use P2P::qBittorrent::Client;

subtest 'add, torrents, files, priorities, delete' => sub {
    my $ua = TestMockUA->new(handler => sub ($req) {
        my $path = $req->uri->path;
        return ok_res('Ok.') if $path eq '/api/v2/auth/login';
        return ok_res('Ok.') if $path eq '/api/v2/torrents/add';
        return ok_res('Ok.') if $path eq '/api/v2/torrents/filePrio';
        return ok_res('Ok.') if $path eq '/api/v2/torrents/delete';

        if ($path eq '/api/v2/torrents/info') {
            return json_res([
                {
                    hash           => 'abc123',
                    name           => 'Café.東京.Release',
                    state          => 'downloading',
                    size           => 1024,
                    progress       => 0.5,
                    added_on       => 1700000000,
                    time_active    => 60,
                    last_activity  => 1700000060,
                    seen_complete  => 0,
                    availability   => 1.5,
                    num_complete   => 10,
                    dlspeed        => 5000,
                    upspeed        => 1000,
                    eta            => 120,
                    num_leechs     => 2,
                    num_incomplete => 3,
                },
                {
                    hash => 'def456',
                    name => 'Minimal.Torrent',
                    size => undef,
                },
            ]);
        }
        if ($path eq '/api/v2/torrents/files') {
            return json_res([
                { index => 0, name => '映画.mkv',   priority => 1,     size => 1000, progress => 0.5 },
                { index => 1, name => 'sample.mkv', priority => undef, size => 24 },
            ]);
        }
        return err_res(404, 'Not Found');
    });

    my $client = P2P::qBittorrent::Client->new(
        username => 'admin',
        password => 'secret',
        ua       => $ua,
    );
    my $qbt = P2P::qBittorrent->new(client => $client);

    my $magnet = 'magnet:?xt=urn:btih:abc123&dn=Sample+Release';
    is($qbt->add($magnet, category => 'movies', savepath => '/downloads', paused => 'true'), 1, 'add with options');
    like($ua->requests->[-1]->content, qr/category=movies/,          'add sends category');
    like($ua->requests->[-1]->content, qr/savepath=%2Fdownloads/,    'add sends encoded savepath');
    like($ua->requests->[-1]->content, qr/paused=true/,              'add sends paused');

    my $torrents = $qbt->torrents(filter => 'downloading', category => 'movies');
    like($ua->requests->[-1]->uri->query, qr/filter=downloading/, 'torrents forwards filter');
    like($ua->requests->[-1]->uri->query, qr/category=movies/,    'torrents forwards category');
    is(scalar $torrents->@*, 2, 'returned 2 torrents');

    my ($t1, $t2) = $torrents->@*;
    isa_ok($t1, 'P2P::qBittorrent::Torrent');
    is($t1->hash,    'abc123',            'torrent hash');
    is($t1->name,    'Café.東京.Release', 'torrent UTF-8 name');
    is($t1->state,   'downloading',       'torrent state');
    is($t1->dlspeed, 5000,                'torrent dlspeed');

    is($t2->hash, 'def456', 'second torrent hash');
    is($t2->size, undef,    'null optional torrent field stays undef');

    my $files = $t1->files;
    like($ua->requests->[-1]->uri->query, qr/hash=abc123/, 'files queries by torrent hash');
    is(scalar $files->@*, 2, 'returned 2 files');
    isa_ok($files->[0], 'P2P::qBittorrent::File');
    is($files->[0]->name,     '映画.mkv', 'file UTF-8 name');
    is($files->[0]->priority, 1,          'file priority');
    is($files->[1]->priority, undef,      'null optional file field stays undef');

    is($t1->set_file_priorities([0, 1], 0), 1, 'set_file_priorities accepts arrayref');
    like($ua->requests->[-1]->content, qr/hash=abc123/, 'filePrio sends hash');
    like($ua->requests->[-1]->content, qr/id=0%7C1/,    'filePrio joins arrayref with pipe');
    like($ua->requests->[-1]->content, qr/priority=0/,  'filePrio sends priority');

    is($t1->setFilePriorities('1', 7), 1, 'setFilePriorities alias accepts string');
    like($ua->requests->[-1]->content, qr/id=1/,       'string id forwarded');
    like($ua->requests->[-1]->content, qr/priority=7/, 'priority forwarded');

    is($t1->delete, 1, 'delete defaults to deleteFiles=false');
    like($ua->requests->[-1]->content, qr/hashes=abc123/,     'delete sends hash');
    like($ua->requests->[-1]->content, qr/deleteFiles=false/, 'deleteFiles=false by default');

    is($t1->delete(1), 1, 'delete(1) sends deleteFiles=true');
    like($ua->requests->[-1]->content, qr/deleteFiles=true/, 'deleteFiles=true when requested');
};

subtest 'live transfer_info, transferInfo, download_speed, upload_speed' => sub {
    my $calls = 0;
    my $ua = TestMockUA->new(handler => sub ($req) {
        return json_res({}) if $req->uri->path eq '/api/v2/transfer/info' && ++$calls == 1;
        return json_res({
            dl_info_speed => 1000 * $calls,
            up_info_speed => 500 * $calls,
        }) if $req->uri->path eq '/api/v2/transfer/info';
        return err_res(404, 'Not Found');
    });

    my $qbt = P2P::qBittorrent->new(client => P2P::qBittorrent::Client->new(ua => $ua));

    is($qbt->download_speed, 0,    'download_speed defaults to 0 when key missing');
    is($qbt->download_speed, 2000, 'download_speed is live (not cached)');
    is($qbt->upload_speed,   1500, 'upload_speed is live (not cached)');
    is($qbt->transfer_info->{dl_info_speed}, 4000, 'transfer_info returns live hashref');
    is($qbt->transferInfo->{up_info_speed},  2500, 'transferInfo alias returns live hashref');
};

subtest 'constructor forwards host/port/scheme/timeout to default client' => sub {
    my $qbt = P2P::qBittorrent->new(
        username => 'alice',
        password => 'pw',
        host     => '10.0.0.5',
        port     => 8443,
        scheme   => 'https',
        timeout  => 15,
    );

    my $c = $qbt->client;
    is($c->username, 'alice',    'username forwarded');
    is($c->password, 'pw',       'password forwarded');
    is($c->host,     '10.0.0.5', 'host forwarded');
    is($c->port,     8443,       'port forwarded');
    is($c->scheme,   'https',    'scheme forwarded');
    is($c->timeout,  15,         'timeout forwarded');
};

done_testing;
