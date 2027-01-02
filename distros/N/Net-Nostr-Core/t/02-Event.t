#!/usr/bin/perl

use strictures 2;
use Scalar::Util qw(dualvar);

use Test2::V0 -no_srand => 1;
# use Test2::Plugin::BailOnFail; # bail out of testing on the first failure
use Clone 'clone';
use Digest::SHA qw(sha256_hex);
use JSON ();
use JSON::XS ();

use lib 't/lib';
use TestFixtures qw(%FIATJAF_EVENT @REAL_EVENTS);

use Net::Nostr::Key;
use Net::Nostr::Event;
use Net::Nostr::Filter;
use Crypt::PK::ECC;

my $EVENT = Net::Nostr::Event->new(%FIATJAF_EVENT);

subtest 'new()' => sub {
    my $event = Net::Nostr::Event->new(
        content => $EVENT->content,
        pubkey => $EVENT->pubkey,
        kind => $EVENT->kind,
        sig => $EVENT->sig,
        created_at => $EVENT->created_at
    );
    is($event->id, $EVENT->id, 'automatically calculates id');
    is(ref($event), 'Net::Nostr::Event', 'constructs a Net::Nostr::Event');

    $event = Net::Nostr::Event->new(
        content => '',
        pubkey => 'b' x 64,
        kind => 1,
    );
    is($event->created_at, time(), 'automatically determines created_at');

};

subtest 'decimal kinds have one representation before and after signing' => sub {
    my $key = Net::Nostr::Key->new;
    for my $kind (0, 1, 30023, 65535) {
        my $padded = "000$kind";
        my %args = (pubkey => $key->pubkey_hex, created_at => 10,
                    tags => [['d', '001']], content => '001');
        my $event = Net::Nostr::Event->new(%args, kind => $padded);
        my $canonical = Net::Nostr::Event->new(%args, kind => $kind);
        is('' . $event->kind, "$kind", "$padded has the canonical kind");
        is($padded, "000$kind", 'caller scalar unchanged');
        is($event->json_serialize, $canonical->json_serialize, 'same signing bytes');
        is($event->id, $canonical->id, 'same event ID');
        $key->sign_event($event);
        my $copy = Net::Nostr::Event->from_wire(JSON::decode_json(JSON::encode_json($event->to_hash)));
        ok($copy->validate, 'signature survives round trip');
        is($copy->to_hash, $event->to_hash, 'all signed fields preserved');
        my $filter = Net::Nostr::Filter->new(kinds => [$kind]);
        ok($filter->matches($event), 'numeric filter matches before serialization');
        ok($filter->matches($copy), 'numeric filter matches after serialization');
    }
    for my $bad ('065536', '01x', '-01', '1.0', "0\x{661}", JSON::true, JSON::false,
                 dualvar(-1, '1'), dualvar(5.5, '5')) {
        my %args = (%FIATJAF_EVENT, kind => $bad);
        like(dies { Net::Nostr::Event->new(%args) }, qr/kind must be/, 'reject before conversion');
        like(dies { Net::Nostr::Event->from_wire(\%args) }, qr/kind must be/, 'reject invalid wire kind');
    }
};

subtest 'event hashes retain numeric JSON field types' => sub {
    my $key = Net::Nostr::Key->new;
    my $event = $key->create_event(
        kind => 1, created_at => 1000, tags => [['t', '123']], content => '456',
    );
    my $json = JSON::XS->new;
    for my $copy ($event, Net::Nostr::Event->from_wire($event->to_hash)) {
        my $wire = $json->encode($copy->to_hash);
        like $wire, qr/"kind":1(?:,|\})/, 'kind is a JSON number';
        like $wire, qr/"created_at":1000(?:,|\})/, 'timestamp is a JSON number';
        like $wire, qr/"content":"456"/, 'numeric-looking content stays a string';
        like $wire, qr/"tags":\[\["t","123"\]\]/, 'numeric-looking tags stay strings';
        my $decoded = Net::Nostr::Event->from_wire($json->decode($wire));
        is $decoded->id, $event->id, 'round trip preserves the signed event ID';
        ok $decoded->validate, 'round trip preserves the signature';
    }
};

subtest 'json_serialize()' => sub {
    my $event = Net::Nostr::Event->new(
        content => 'hello',
        pubkey => '3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d',
        kind => 1,
        created_at => 1673361254,
        tags => [['p', 'abc123'], ['e', 'def456']]
    );
    my $json = $event->json_serialize;
    my $decoded = JSON::decode_json($json);
    is($decoded->[4], [['p', 'abc123'], ['e', 'def456']], 'tags serialize as array of arrays');
};

subtest 'json_serialize() emits exact UTF-8 bytes for non-ASCII text' => sub {
    my $emoji = "\x{1F600}";
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64,
        kind => 1,
        created_at => 1000,
        tags => [['t', "nostr-$emoji"]],
        content => "hello $emoji",
    );

    my $expected_json = '[0,"' . ('a' x 64) . '",1000,1,[["t","nostr-' . $emoji . '"]],"hello ' . $emoji . '"]';
    utf8::encode($expected_json);

    my $json = $event->json_serialize;
    is($json, $expected_json, 'non-ASCII content and tags serialize as UTF-8 bytes');
    is(unpack('H*', $json),
        '5b302c2261616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161222c313030302c312c5b5b2274222c226e6f7374722df09f9880225d5d2c2268656c6c6f20f09f9880225d',
        'serialized byte sequence is pinned');
    unlike($json, qr/\\u/i, 'non-control Unicode is not escaped as \\u');
    is($event->id, '79af3bfbf6c390409199bfe2405e9597494336996b6e9ac5594f3a6a0b0996cc',
        'event id is pinned for non-ASCII content and tags');
    is($event->id, sha256_hex($expected_json), 'event id hashes the pinned UTF-8 bytes');
};

###############################################################################
# Immutability: body fields are read-only after construction
###############################################################################

subtest 'body fields are read-only' => sub {
    my $event = Net::Nostr::Event->new(
        content => 'hello', pubkey => 'b' x 64, kind => 1,
        created_at => 1673361254, tags => [['e', 'event1']],
    );
    like(dies { $event->id('f' x 64) }, qr/read-only/, 'id is read-only');
    like(dies { $event->pubkey('c' x 64) }, qr/read-only/, 'pubkey is read-only');
    like(dies { $event->kind(2) }, qr/read-only/, 'kind is read-only');
    like(dies { $event->content('changed') }, qr/read-only/, 'content is read-only');
    like(dies { $event->tags([]) }, qr/read-only/, 'tags is read-only');
    like(dies { $event->created_at(9999) }, qr/read-only/, 'created_at is read-only');
};

subtest 'tags are deep-copied on input (no aliasing)' => sub {
    my $tags = [['t', 'original']];
    my $event = Net::Nostr::Event->new(
        pubkey => 'b' x 64, kind => 1, content => 'hello',
        created_at => 1000, tags => $tags,
    );
    my $id_before = $event->id;

    # Mutate the caller's original arrayref
    $tags->[0][1] = 'mutated';
    push @$tags, ['t', 'injected'];

    is($event->tags, [['t', 'original']], 'internal tags unaffected by caller mutation');
    is($event->id, $id_before, 'event ID stable after caller mutates input tags');
};

subtest 'tags accessor returns a deep copy (no output aliasing)' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'b' x 64, kind => 1, content => 'hello',
        created_at => 1000, tags => [['t', 'x']],
    );
    my $id_before = $event->id;

    # Mutate the returned tags
    my $out = $event->tags;
    $out->[0][1] = 'mutated';
    push @$out, ['t', 'injected'];

    is($event->tags, [['t', 'x']], 'internal tags unaffected by output mutation');
    is($event->id, $id_before, 'event ID stable after mutating returned tags');
};

subtest 'to_hash tags are deep-copied (no aliasing)' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'b' x 64, kind => 1, content => 'hello',
        created_at => 1000, tags => [['t', 'x']],
    );
    my $id_before = $event->id;

    my $h = $event->to_hash;
    $h->{tags}[0][1] = 'mutated';

    is($event->tags, [['t', 'x']], 'internal tags unaffected by to_hash mutation');
    is($event->id, $id_before, 'event ID stable after mutating to_hash tags');
};

subtest 'sig is writable (does not affect event ID)' => sub {
    my $event = Net::Nostr::Event->new(
        content => 'hello', pubkey => 'b' x 64, kind => 1,
        created_at => 1673361254, tags => [],
    );
    ok(lives { $event->sig('a' x 128) }, 'sig can be set after construction');
    is($event->sig, 'a' x 128, 'sig value updated');
    ok(lives { $event->sig(undef) }, 'sig can be cleared');
};

subtest 'sig setter rejects invalid values' => sub {
    my $event = Net::Nostr::Event->new(
        content => 'hello', pubkey => 'b' x 64, kind => 1,
        created_at => 1673361254, tags => [],
    );
    like(dies { $event->sig('too-short') },
        qr/sig must be 128-char lowercase hex/,
        'short string rejected');
    like(dies { $event->sig('A' x 128) },
        qr/sig must be 128-char lowercase hex/,
        'uppercase hex rejected');
    like(dies { $event->sig('g' x 128) },
        qr/sig must be 128-char lowercase hex/,
        'non-hex rejected');
    like(dies { $event->sig('') },
        qr/sig must be 128-char lowercase hex/,
        'empty string rejected');
    like(dies { $event->sig(0) },
        qr/sig must be 128-char lowercase hex/,
        'zero rejected');
};

subtest 'created_at 0 is preserved' => sub {
    my $event = Net::Nostr::Event->new(
        content => '', pubkey => 'b' x 64, kind => 1,
        created_at => 0, tags => []
    );
    is($event->created_at, 0, 'created_at of 0 is not overwritten');
};

subtest 'to_hash()' => sub {
    my $event = Net::Nostr::Event->new(%FIATJAF_EVENT);
    my $h = $event->to_hash;
    is($h->{id}, $event->id, 'id');
    is($h->{pubkey}, $event->pubkey, 'pubkey');
    is($h->{created_at}, $event->created_at, 'created_at');
    is($h->{kind}, $event->kind, 'kind');
    is($h->{tags}, $event->tags, 'tags');
    is($h->{content}, $event->content, 'content');
    is($h->{sig}, $event->sig, 'sig');
    is(scalar keys %$h, 7, 'exactly 7 fields');
};

subtest 'kind classification' => sub {
    for my $k (1, 2, 4, 44, 1000, 9999) {
        my $e = Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => $k, content => '', created_at => 1, tags => []
        );
        ok($e->is_regular, "kind $k is regular");
        ok(!$e->is_replaceable, "kind $k is not replaceable");
        ok(!$e->is_ephemeral, "kind $k is not ephemeral");
        ok(!$e->is_addressable, "kind $k is not addressable");
    }
    for my $k (0, 3, 10000, 19999) {
        my $e = Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => $k, content => '', created_at => 1, tags => []
        );
        ok($e->is_replaceable, "kind $k is replaceable");
        ok(!$e->is_regular, "kind $k is not regular");
    }
    for my $k (20000, 25000, 29999) {
        my $e = Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => $k, content => '', created_at => 1, tags => []
        );
        ok($e->is_ephemeral, "kind $k is ephemeral");
        ok(!$e->is_regular, "kind $k is not regular");
    }
    for my $k (30000, 35000, 39999) {
        my $e = Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => $k, content => '', created_at => 1, tags => []
        );
        ok($e->is_addressable, "kind $k is addressable");
        ok(!$e->is_regular, "kind $k is not regular");
    }
};

subtest 'POD: d_tag returns d tag value' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 30023,
        content => '', tags => [['d', 'my-article']],
    );
    is($event->d_tag, 'my-article', 'd_tag returns value of d tag');
};

subtest 'POD: d_tag returns empty string when no d tag' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 30023,
        content => '', tags => [['t', 'nostr']],
    );
    is($event->d_tag, '', 'd_tag returns empty string without d tag');
};

subtest 'POD: d_tag returns empty string for d tag with no value' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 30023,
        content => '', tags => [['d']],
    );
    is($event->d_tag, '', 'd_tag returns empty string for valueless d tag');
};

subtest 'POD: expiration returns timestamp' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'temp',
        tags => [['expiration', '1600000000']],
    );
    is $event->expiration, 1600000000, 'expiration returns numeric timestamp';
};

subtest 'POD: expiration returns undef without tag' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'no expiry',
    );
    ok !defined($event->expiration), 'expiration is undef without tag';
};

subtest 'POD: is_expired' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'temp',
        tags => [['expiration', '1600000000']],
    );
    ok $event->is_expired, 'event with past expiration is expired';

    my $far_future = time() + 86400 * 365 * 10;
    my $fresh = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'fresh',
        tags => [['expiration', "$far_future"]],
    );
    ok !$fresh->is_expired, 'event with future expiration is not expired';

    my $permanent = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'permanent',
    );
    ok !$permanent->is_expired, 'event without expiration is not expired';
};

subtest 'POD: is_expired with custom time' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'temp',
        tags => [['expiration', '1600000000']],
    );
    ok $event->is_expired(1600000001), 'expired when now > expiration';
    ok !$event->is_expired(1500000000), 'not expired when now < expiration';
};

subtest 'POD: is_protected' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'secret',
        tags => [['-']],
    );
    ok $event->is_protected, 'event with ["-"] tag is protected';

    my $normal = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'public',
        tags => [['t', 'test']],
    );
    ok !$normal->is_protected, 'event without ["-"] tag is not protected';
};

subtest 'verify_sig()' => sub {
    my $key = Net::Nostr::Key->new;
    my $event = Net::Nostr::Event->new(
        pubkey => $key->pubkey_hex, kind => 1, content => 'test',
        created_at => 1000, tags => []
    );
    my $sig_hex = unpack 'H*', $key->schnorr_sign(pack 'H*', $event->id);
    $event->sig($sig_hex);
    ok($event->verify_sig($key), 'valid sig verifies');

    my $other_key = Net::Nostr::Key->new;
    like(dies { $event->verify_sig($other_key) },
        qr/pubkey does not match/, 'wrong key croaks');
};

subtest 'validate()' => sub {
    my $key = Net::Nostr::Key->new;
    my $event = $key->create_event(kind => 1, content => 'validate me', tags => []);
    ok($event->validate, 'fully signed event validates');
};

subtest 'validate() accepts real ecosystem-signed events (NIP-01 BIP-340 over raw id bytes)' => sub {
    for my $data (@REAL_EVENTS) {
        my $event = Net::Nostr::Event->new(%$data);
        ok($event->validate, "real event $data->{id} validates");
    }
};

subtest 'signatures we produce verify under the standard raw-id-bytes convention' => sub {
    my $key = Net::Nostr::Key->new;
    my $event = $key->create_event(kind => 1, content => 'interop', tags => []);

    # Independently verify with BIP-340 over the 32 raw bytes of the id, exactly
    # as every standard Nostr implementation does. A signature over the hex
    # string (the historical bug) would fail this check.
    my $pk = Crypt::PK::ECC->new;
    $pk->import_key_raw("\x02" . pack('H*', $event->pubkey), 'secp256k1');
    my $verifier = Crypt::PK::ECC::Schnorr->new(\$pk->export_key_der('public'));
    ok(
        $verifier->verify_message(pack('H*', $event->id), pack('H*', $event->sig)),
        'produced signature verifies over raw 32-byte id'
    );
};

subtest 'validate() recomputes id' => sub {
    my $key = Net::Nostr::Key->new;
    my $event = $key->create_event(kind => 1, content => 'test', tags => []);
    # Tamper with the stored id by constructing with a wrong id
    my $bad = Net::Nostr::Event->new(
        id => 'f' x 64,
        pubkey => $event->pubkey, kind => 1, content => 'test',
        created_at => $event->created_at, tags => [],
        sig => $event->sig,
    );
    like(dies { $bad->validate }, qr/id does not match/, 'tampered id detected');
};

subtest 'validate() requires sig' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'unsigned',
    );
    like(dies { $event->validate }, qr/sig is required/, 'unsigned event fails validate');
};

subtest 'validate() detects bad signature' => sub {
    my $key = Net::Nostr::Key->new;
    my $event = Net::Nostr::Event->new(
        pubkey => $key->pubkey_hex, kind => 1, content => 'test',
        created_at => 1000, tags => [],
        sig => 'a' x 128,
    );
    like(dies { $event->validate }, qr/signature is invalid/, 'bad sig fails validate');
};

subtest 'new() rejects missing pubkey' => sub {
    like(
        dies { Net::Nostr::Event->new(kind => 1, content => 'hello') },
        qr/pubkey is required/,
        'missing pubkey croaks'
    );
};

subtest 'new() rejects invalid pubkey' => sub {
    like(
        dies { Net::Nostr::Event->new(pubkey => 'abc', kind => 1, content => 'hello') },
        qr/pubkey must be 64-char lowercase hex/,
        'short pubkey croaks'
    );
    like(
        dies { Net::Nostr::Event->new(pubkey => 'G' x 64, kind => 1, content => 'hello') },
        qr/pubkey must be 64-char lowercase hex/,
        'non-hex pubkey croaks'
    );
    like(
        dies { Net::Nostr::Event->new(pubkey => 'A' x 64, kind => 1, content => 'hello') },
        qr/pubkey must be 64-char lowercase hex/,
        'uppercase hex pubkey croaks'
    );
};

subtest 'new() rejects missing kind' => sub {
    like(
        dies { Net::Nostr::Event->new(pubkey => 'a' x 64, content => 'hello') },
        qr/kind is required/,
        'missing kind croaks'
    );
};

subtest 'new() rejects missing content' => sub {
    like(
        dies { Net::Nostr::Event->new(pubkey => 'a' x 64, kind => 1) },
        qr/content is required/,
        'missing content croaks'
    );
};

subtest 'new() rejects invalid sig' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'hello',
            sig => 'not-a-sig',
        ) },
        qr/sig must be 128-char lowercase hex/,
        'invalid sig croaks'
    );
};

subtest 'new() rejects invalid id' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'hello',
            id => 'short',
        ) },
        qr/id must be 64-char lowercase hex/,
        'invalid id croaks'
    );
};

subtest 'new() allows omitted sig (unsigned event)' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'hello',
    );
    ok !defined($event->sig), 'unsigned event has undef sig';
};

subtest 'new() rejects empty string sig' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'hello',
            sig => '',
        ) },
        qr/sig must be 128-char lowercase hex/,
        'empty string sig rejected in constructor'
    );
};


###############################################################################
# created_at validation
###############################################################################

subtest 'new() rejects non-numeric created_at' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            created_at => 'not-a-number',
        ) },
        qr/created_at must be a non-negative integer/,
        'non-numeric created_at rejected'
    );
};

subtest 'new() rejects negative created_at' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            created_at => -1,
        ) },
        qr/created_at must be a non-negative integer/,
        'negative created_at rejected'
    );
};

subtest 'new() rejects float created_at' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            created_at => 1000.5,
        ) },
        qr/created_at must be a non-negative integer/,
        'float created_at rejected'
    );
};

subtest 'new() accepts valid created_at values' => sub {
    ok(lives { Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'test',
        created_at => 0, tags => [],
    ) }, 'created_at 0 accepted');
    ok(lives { Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'test',
        created_at => 1700000000, tags => [],
    ) }, 'created_at epoch accepted');
};

###############################################################################
# tags validation
###############################################################################

subtest 'new() rejects non-arrayref tags' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            tags => 'not-an-array',
        ) },
        qr/tags must be an arrayref/,
        'string tags rejected'
    );
};

subtest 'new() rejects tag that is not an arrayref' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            tags => ['not-an-arrayref'],
        ) },
        qr/each tag must be an arrayref/,
        'non-arrayref tag rejected'
    );
};

subtest 'new() rejects tag with undef element' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            tags => [['e', undef]],
        ) },
        qr/tag elements must be defined strings/,
        'undef tag element rejected'
    );
};

subtest 'new() rejects tag with ref element' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            tags => [['e', { nested => 1 }]],
        ) },
        qr/tag elements must be defined strings/,
        'hashref tag element rejected'
    );
};

subtest 'new() rejects falsey non-undef tags' => sub {
    for my $bad (0, '', '0') {
        like(
            dies { Net::Nostr::Event->new(
                pubkey => 'a' x 64, kind => 1, content => 'test',
                tags => $bad,
            ) },
            qr/tags must be an arrayref/,
            "tags => '$bad' rejected"
        );
    }
};

subtest 'new() accepts valid tags' => sub {
    ok(lives { Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'test',
        tags => [['p', 'b' x 64], ['e', 'c' x 64, 'wss://relay.com']],
    ) }, 'valid tags accepted');
    ok(lives { Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'test',
        tags => [],
    ) }, 'empty tags array accepted');
};

subtest 'new() rejects unknown arguments' => sub {
    like(
        dies { Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, content => 'test',
            tags => [], bogus => 'value',
        ) },
        qr/unknown.+bogus/i,
        'unknown argument rejected'
    );
};

###############################################################################
# from_wire: strict wire parser
###############################################################################

subtest 'from_wire accepts complete event hash' => sub {
    my $h = $EVENT->to_hash;
    my $event = Net::Nostr::Event->from_wire($h);
    is $event->id, $EVENT->id, 'id preserved';
    is $event->pubkey, $EVENT->pubkey, 'pubkey preserved';
    is $event->created_at, $EVENT->created_at, 'created_at preserved';
    is $event->kind, $EVENT->kind, 'kind preserved';
    is $event->tags, $EVENT->tags, 'tags preserved';
    is $event->content, $EVENT->content, 'content preserved';
    is $event->sig, $EVENT->sig, 'sig preserved';
};

subtest 'from_wire rejects missing id' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{id};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/id is required/, 'missing id rejected');
};

subtest 'from_wire rejects missing pubkey' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{pubkey};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/pubkey is required/, 'missing pubkey rejected');
};

subtest 'from_wire rejects missing created_at' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{created_at};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/created_at is required/, 'missing created_at rejected');
};

subtest 'from_wire rejects missing kind' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{kind};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/kind is required/, 'missing kind rejected');
};

subtest 'from_wire rejects missing tags' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{tags};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/tags is required/, 'missing tags rejected');
};

subtest 'from_wire rejects missing content' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{content};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/content is required/, 'missing content rejected');
};

subtest 'from_wire rejects missing sig' => sub {
    my $h = $EVENT->to_hash;
    delete $h->{sig};
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/sig is required/, 'missing sig rejected');
};

subtest 'from_wire does not default created_at' => sub {
    my $h = $EVENT->to_hash;
    $h->{created_at} = undef;
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/created_at is required/, 'undef created_at rejected');
};

subtest 'from_wire does not default tags' => sub {
    my $h = $EVENT->to_hash;
    $h->{tags} = undef;
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/tags is required/, 'undef tags rejected');
};

subtest 'from_wire rejects falsey non-arrayref tags' => sub {
    my $h = $EVENT->to_hash;
    $h->{tags} = 0;
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/tags must be an arrayref/,
        'tags => 0 rejected via from_wire');
};

subtest 'from_wire does not compute id' => sub {
    my $h = $EVENT->to_hash;
    $h->{id} = undef;
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/id is required/, 'undef id rejected');
};

subtest 'from_wire still validates formats' => sub {
    my $h = $EVENT->to_hash;
    $h->{pubkey} = 'ZZZZ';
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/pubkey must be 64-char/, 'bad pubkey format rejected');

    $h = $EVENT->to_hash;
    $h->{id} = 'short';
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/id must be 64-char/, 'bad id format rejected');

    $h = $EVENT->to_hash;
    $h->{sig} = 'bad';
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/sig must be 128-char/, 'bad sig format rejected');

    $h = $EVENT->to_hash;
    $h->{kind} = -1;
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/kind must be/, 'bad kind rejected');
};

subtest 'from_wire rejects unknown fields' => sub {
    my $h = $EVENT->to_hash;
    $h->{bogus} = 'value';
    like(dies { Net::Nostr::Event->from_wire($h) }, qr/unknown.+bogus/i, 'unknown field rejected');
};

subtest 'from_wire round-trips with to_hash' => sub {
    my $h = $EVENT->to_hash;
    my $event = Net::Nostr::Event->from_wire($h);
    my $h2 = $event->to_hash;
    is $h2, $h, 'round-trip preserves all fields';
};

###############################################################################
# _tags: internal no-copy accessor
###############################################################################

subtest '_tags returns raw arrayref without copying' => sub {
    my $event = Net::Nostr::Event->new(
        pubkey => 'a' x 64, kind => 1, content => 'test',
        tags => [['p', 'b' x 64], ['e', 'c' x 64]],
    );

    # _tags returns the same reference every time (no deep copy)
    my $raw1 = $event->_tags;
    my $raw2 = $event->_tags;
    ok ref($raw1) eq 'ARRAY', '_tags returns an arrayref';
    ok $raw1 == $raw2, '_tags returns the same reference on repeated calls';

    # tags() returns a different reference (deep copy)
    my $copy = $event->tags;
    ok $copy != $raw1, 'tags() returns a different reference than _tags()';

    # content is equivalent
    is $copy, $raw1, 'tags() and _tags() have equivalent content';
};

done_testing;
