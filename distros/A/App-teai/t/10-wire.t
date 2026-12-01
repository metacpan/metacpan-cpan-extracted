use v5.36;
use lib 'lib';
use Test::More 0.96;
use Time::HiRes ();
use Cpanel::JSON::XS ();
use App::teai::Wire qw(valid_id MAX_PAYLOAD ns session_subject parse_subject encode_payload
    decode_payload parse_ack iso_time utc_time utc_now text_in new_msg_id pub_header format_human format_json
    parse_address address_text project_subject utc_epoch);

sub dies :prototype(&) ($c) { eval { $c->(); 1 } ? undef : $@ }

ok valid_id('codex-a1b2c3d4e5'); ok !valid_id([1]); ok !valid_id(Cpanel::JSON::XS::true()); ok !valid_id('a.b'); ok !valid_id(''); ok !valid_id('x' x 65);
is MAX_PAYLOAD(), 1047552;
is ns(7*86400), 604800000000000;
is session_subject('bob-1','ann-2'), 'teai.s.bob-1.ann-2';
is App::teai::Err::code(dies { session_subject('a.b','c') }), 2;
is_deeply parse_subject('teai.s.bob-1.ann-2'), {type=>'s', to=>'bob-1', from=>'ann-2'};
is parse_subject('teai.x.a.b'), undef;
is_deeply parse_ack('$JS.ACK.TEAI.s_bob.2.17.9.1795557533503022252.0'),
  {stream=>'TEAI', consumer=>'s_bob', delivered=>2, seq=>17, cseq=>9, time_ns=>'1795557533503022252', pending=>0};
is parse_ack('$JS.ACK.dom.hash.TEAI.s_bob.2.17.9.1795557533503022252.0.tok'), undef;
is iso_time('1795557533503022252'), '2026-11-24T21:58:53.503Z';
is utc_time('2026-11-26T18:36:22.524299836Z'), '2026-11-26T18:36:22.524Z', 'utc_time keeps milliseconds';
is utc_time('2026-11-27T01:06:22.5+06:30'), '2026-11-26T18:36:22.500Z', 'utc_time applies an offset';
is utc_time('2026-01-01T02:00:00-03:00'), '2026-01-01T05:00:00.000Z', 'utc_time without a fraction';
is utc_time('soon'), 'soon', 'utc_time passes anything else through';
is utc_time('2026-13-01T00:00:00Z'), '2026-13-01T00:00:00Z', 'utc_time passes an impossible date through';
is utc_time(undef), undef, 'utc_time of undef';
is_deeply decode_payload(encode_payload({kind=>'ask', body=>"\x{263A}", thread=>'T'})), {kind=>'ask', body=>"\x{263A}", thread=>'T'};
is encode_payload({kind=>'msg', body=>'b', re=>undef}), '{"body":"b","kind":"msg"}';
is decode_payload('not json'), undef; is decode_payload('{"kind":"other"}'), undef;
for my $raw (map { qq({"kind":"msg",$_}) } q("re":"42junk"), q("re":0), q("re":-1), q("re":1.5), q("re":[1]), q("re":true),
    q("thread":["T"]), q("thread":"a.b"), q("thread":true), q("body":{}), q("body":[]), q("status":[]), q("status":"x"),
    q("body":7), q("body":1.5), q("body":true), q("body":false), q("body":123456789012345678901234567890),
    q("body":null), q("re":null), q("thread":null), q("status":null)) {
    is decode_payload($raw), undef, "refused $raw";
}
{
    my $p = decode_payload(q({"kind":"reply","re":"42","thread":"T","body":"7","status":{"exit":1}}));
    ok $p && $p->{re} == 42 && $p->{body} eq "7" && $p->{status}{exit} == 1, "string re normalised, string body kept";
    is decode_payload(q({"kind":"reply","re":42,"body":"123456789012345678901234567890"}))->{body},
        "123456789012345678901234567890", "a digit string is a string body";
    is_deeply decode_payload(q({"kind":"msg","body":"b","project":null,"agent":null,"role":null})), {kind=>"msg", body=>"b"},
        "null project, agent and role are absent";
}
like App::teai::Err::msg(dies { encode_payload({kind=>'msg', body=>'x' x 1048000}) }), qr/\Amessage too large \(\d+ bytes, limit 1047552\)\z/;
my ($s, $bad) = text_in("ok\xff"); is $s, "ok\x{FFFD}"; ok $bad;
($s, $bad) = text_in("ok"); ok !$bad;
like new_msg_id(), qr/\A[0-9a-f]{32}\z/;
is pub_header('ab'), "NATS/1.0\r\nNats-Msg-Id: ab\r\n\r\n";

is format_human({seq=>5, time=>'2026-11-25T00:00:00.000Z', from=>'a', to=>'b', kind=>'reply',
    re=>3, thread=>'T', body=>"x\n\n", delivered=>2}),
  "--- #5 2026-11-25T00:00:00.000Z a -> b reply re=3 thread=T delivered=2\nx\n";
is format_human({seq=>1, time=>'t', from=>'a', to=>'b', kind=>'msg', body=>'y', delivered=>1, status=>{b=>1,a=>2}}),
  qq{--- #1 t a -> b msg status={"a":2,"b":1}\ny\n};
my $j = format_json({seq=>1, kind=>'msg', body=>'b', reply=>'r', delivered=>3});
is $j, '{"body":"b","kind":"msg","seq":1}';

is encode_payload({kind=>'msg', body=>"a/b \x{263A}"}),
    qq({"body":"a/b \xe2\x98\xba","kind":"msg"}), 'utf8 bytes, slash not escaped';
is format_json({seq=>2, body=>"\x{263A}", status=>{exit=>0}}),
    qq({"body":"\x{263A}","seq":2,"status":{"exit":0}}), 'format_json gives characters';
is decode_payload(qq({"kind":"msg","body":"\xff"})), undef, 'invalid UTF-8 is not a payload';
{
    my $big = encode_payload({kind=>'msg', body=>"\x{e9}" x 520000});
    my $t0 = Time::HiRes::time();
    my $p = decode_payload($big);
    my $took = Time::HiRes::time() - $t0;
    is length($p->{body} // ''), 520000, 'near-limit two-byte body round-trips';
    cmp_ok $took, '<', 2, 'and decodes well within the ping tolerance';
}

is_deeply parse_address('live:P'), { type => 'live', project => 'P' }, 'live:P';
is_deeply parse_address('role:P/rev'), { type => 'role', project => 'P', role => 'rev' }, 'role:P/R';
is_deeply parse_address('session:codex-aaaaaaaaaa'), { type => 'session', id => 'codex-aaaaaaaaaa' }, 'session:ID';
is parse_address($_), undef, "'$_' refused" for 'live:', 'role:P', 'role:P/', 'role:/R', 'role:P/R/x', 'live:a.b',
    'P', 'session:', 'session:a.b', "live:P\n", 'LIVE:P', 'live:P/R', 'role:P/a b', ' live:P';
is parse_address($_), undef, 'a non-string refused' for undef, [], {};
is_deeply parse_address('project:P'), { type => 'project', project => 'P' }, 'project:P';
is parse_address($_), undef, "'$_' refused" for 'project:', 'project:a.b', 'project:P/R', 'PROJECT:P', "project:P\n";
is address_text(parse_address($_)), $_, "address_text gives '$_' back" for 'live:P', 'role:P/rev', 'session:codex-aaaaaaaaaa',
    'project:P';
is dies { address_text({ type => 'group', project => 'P' }) }, "unknown address type 'group'\n",
    'address_text dies on an unknown type';
{
    my @warned;
    local $SIG{__WARN__} = sub ($w) { push @warned, $w };
    is dies { address_text({ project => 'P', role => 'R' }) }, "unknown address type ''\n", 'and on none';
    is_deeply \@warned, [], 'without a warning';
}

is decode_payload('{"kind":"msg","body":"b","via":"live:P"}')->{via}, 'live:P', 'via live:P kept';
is decode_payload('{"kind":"ask","body":"b","via":"role:P/rev"}')->{via}, 'role:P/rev', 'via role:P/R kept';
is decode_payload('{"kind":"msg","body":"b","via":"project:P"}')->{via}, 'project:P', 'via project:P kept';
for my $v ('"x"', '7', '{}', '[]', 'true', 'null', '"session:a"', '"live:a.b"', '"project:a.b"') {
    my $p = decode_payload(qq({"kind":"msg","body":"b","via":$v}));
    ok $p && $p->{body} eq 'b' && !exists $p->{via}, "via $v dropped, the message kept";
}
is encode_payload({kind=>'msg', body=>'b', via=>'live:P'}), '{"body":"b","kind":"msg","via":"live:P"}', 'via encoded';
{
    my $t = '2026-11-25T00:00:00.000Z';
    my %r = (seq => 5, time => $t, from => 'a', to => 'b', kind => 'msg', body => 'body');
    is format_human({ %r, thread => 'T', via => 'live:P' }), "--- #5 $t a -> b msg thread=T via=live:P\nbody\n",
        'format_human shows via after thread';
    is format_human({ %r, kind => 'ask', via => 'role:P/rev', delivered => 2 }),
        "--- #5 $t a -> b ask via=role:P/rev delivered=2\nbody\n", 'and before delivered';
    is format_human({ %r, via => 'project:P' }), "--- #5 $t a -> b msg via=project:P\nbody\n", 'format_human shows via=project:P';
    is format_json({ seq => 5, kind => 'msg', body => 'b', via => 'live:P' }), '{"body":"b","kind":"msg","seq":5,"via":"live:P"}',
        'format_json keeps via';
}

is_deeply parse_subject('teai.p.P.codex-aaaaaaaaaa'), { type => 'p', project => 'P', to => 'project:P', from => 'codex-aaaaaaaaaa' },
    'parse_subject of project mail';
is parse_subject($_), undef, "parse_subject refuses '$_'" for 'teai.p.P', 'teai.p.a.b.c', 'teai.p..b', 'teai.P.a.b';
is project_subject('P', 'codex-aaaaaaaaaa'), 'teai.p.P.codex-aaaaaaaaaa', 'project_subject';
is App::teai::Err::code(dies { project_subject('a.b', 'c') }), 2, 'project_subject refuses an invalid project';
is App::teai::Err::code(dies { project_subject('P', undef) }), 2, 'and an invalid sender';
is format_human({ seq => 7, time => 't', %{ parse_subject('teai.p.P.ann-2') }, kind => 'msg', body => 'x' }),
    "--- #7 t ann-2 -> project:P msg\nx\n", 'format_human of project mail shows -> project:P';
{
    my $t0 = Time::HiRes::time();
    my $e = utc_epoch(utc_now());
    ok defined $e && abs($e - $t0) < 1, 'utc_epoch of utc_now is now';
    is utc_epoch('2026-11-25T00:00:01.250Z'), 1795564801.25, 'utc_epoch keeps milliseconds';
    is utc_epoch(iso_time('1795557533503022252')), 1795557533.503, 'and reads iso_time';
    is utc_epoch($_), undef, 'utc_epoch of ' . ($_ // 'undef') . ' is undef'
        for undef, '', 'soon', '2026-11-25T00:00:01Z', '2026-13-01T00:00:00.000Z', '2026-11-25T00:00:01.250+01:00', [];
}

done_testing;
