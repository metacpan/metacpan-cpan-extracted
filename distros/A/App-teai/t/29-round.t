use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Cwd ();
use Digest::SHA qw(sha1_hex);
use Encode qw(encode_utf8);
use File::Temp qw(tempdir);
use JSON::PP ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai ();
use App::teai::Config;
use App::teai::Bus;

my $admin = '{user: admin, password: a}';
my $srv = TempNats->start(conf => "authorization { users = [ $admin ] }");
sub env (%e) { $srv->env(TEAI_USER => 'admin', TEAI_PASSWORD => 'a', %e) }
my $base = env();
my $json = JSON::PP->new->utf8->canonical;

my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
sub jcall ($m, @a) { $bus->await(sub ($done) { $bus->js->$m(@a, $done) }) }
sub round ($f, @a) {
    require App::teai::Round;
    my $sub = App::teai::Round->can($f);
    $bus->await(sub ($done) { $sub->($bus, @a, $done) });
}
sub info ($s) { call('consumer_info', $s) // {} }
sub last_seq () { jcall('stream_info', 'TEAI')->{state}{last_seq} }
sub record_of ($p, $t) { my $v = call('kv_get', 'teai_rounds', "$p.$t"); defined $v ? $json->decode($v) : undef }
sub lines ($o) { [map { $json->decode($_) } split /\n/, $o] }
sub seq_of ($o) { $o =~ /\A(\d+)\n\z/ ? $1 : undef }
sub scans () { scalar grep { $_->{name} !~ /\As_/ } @{ jcall('consumer_list', 'TEAI')->{consumers} } }
sub state_of ($p, $t, $name) { (grep { $_->{name} eq $name } @{ round('status', $p, $t)->{members} })[0] }
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub run_capture (@args) {
    my $file = $srv->dir . '/in_process.err';
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $file or die $!;
    my $rc = App::teai::run(@args);
    open STDERR, '>&', $save or die $!;
    open my $in, '<', $file or die $!;
    return ($rc, do { local $/; <$in> } // '');
}

sub in_process (@args) {
    my ($of, $ef) = map { $srv->dir . "/in_process.$_" } qw(out err);
    open my $so, '>&', \*STDOUT or die $!;
    open my $se, '>&', \*STDERR or die $!;
    open STDOUT, '>', $of or die $!;
    open STDERR, '>', $ef or die $!;
    my $rc = App::teai::run(@args);
    open STDOUT, '>&', $so or die $!;
    open STDERR, '>&', $se or die $!;
    my ($o, $e) = map { open my $f, '<', $_ or die $!; local $/; <$f> // '' } $of, $ef;
    return ($rc, $o, $e);
}
sub delete_msg ($seq) { call('_api', 'STREAM.MSG.DELETE.TEAI', { seq => 0 + $seq }) }
sub pump ($secs) { my $w; $bus->await(sub ($done) { $w = EV::timer $secs, 0, sub { $done->(1) } }) }

($rc, $out, $err) = teai($base, 'join', '--agent', 'claude');
my ($l) = $out =~ /\Aexport TEAI_SESSION=(\S+)\n\z/ or BAIL_OUT("no lead session: $out$err");
my $le = env(TEAI_SESSION => $l, TEAI_PROJECT => 'P', TEAI_ROLE => 'lead');
my ($ma, $mb, $mc, $md, $mx) = map { call('create_session', 'codex') } 1 .. 5;
my $brief = "Round one: answer \x{263a} in one line\n";
my $bytes = encode_utf8($brief);
my ($sa, $sb, $sc, $ra, $rb, $mark);

my $rel = $srv->dir . '/release-a';
my $bg;
END { if ($bg && $srv) { local $?; open my $f, '>', $rel; $bg->wait(30) } }

{
    ($rc, $out, $err) = teai({ %$le, STDIN => $bytes }, 'round', 'start', '--thread', 'R1', "b=$mb", "a=$ma");
    is $rc, 0, 'round start' or diag $err;
    is $err, '', 'quietly';
    ($sa, $sb) = $out =~ /\Aa \Q$ma\E (\d+)\nb \Q$mb\E (\d+)\n\z/ or diag $out;
    ok $sa && $sb && $sa < $sb, 'one brief per member, sent in name order';
    my $rec = record_of('P', 'R1');
    is_deeply [sort keys %$rec], [qw(brief created lead members project thread)], 'record keys';
    is_deeply $rec->{brief}, { bytes => length $bytes, sha1 => sha1_hex($bytes) }, 'brief bytes and sha1 over UTF-8';
    is_deeply $rec->{members}, { a => { session => $ma, seqs => [$sa] }, b => { session => $mb, seqs => [$sb] } },
        'members with their brief seqs';
    is_deeply [@$rec{qw(lead project thread)}], [$l, 'P', 'R1'], 'lead, project and thread';
    like $rec->{created}, qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/, 'created in UTC';
    for my $case ([$ma, $sa], [$mb, $sb]) {
        my ($s, $seq) = @$case;
        my $m = call('message', $seq);
        is_deeply [@$m{qw(kind from to thread body project agent role)}], ['msg', $l, $s, 'R1', $brief, 'P', 'claude', 'lead'],
            "brief #$seq: a msg on R1 from the lead";
        is info($s)->{num_pending}, 1, "the inbox of $s holds it";
    }
}

{
    $mark = last_seq();
    ($rc, $out, $err) = teai({ %$le, STDIN => $bytes }, 'round', 'start', '--thread', 'R1', "a=$ma");
    is $rc, 2, 'start of an existing round exits 2';
    is $err, "teai: round R1 exists in project P; add --add to add members\n", 'and says to add --add';
    is last_seq(), $mark, 'nothing sent';

    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R1', '--add', "c=$mc");
    is $rc, 0, 'start --add' or diag $err;
    ($sc) = $out =~ /\Ac \Q$mc\E (\d+)\n\z/ or diag $out;
    my $m = call('message', $sc);
    is sha1_hex(encode_utf8($m->{body})), sha1_hex($bytes), 'the added member gets the round brief from the stream';
    is_deeply [@$m{qw(from to thread)}], [$l, $mc, 'R1'], 'from the lead on R1';
    my $rec = record_of('P', 'R1');
    is_deeply [sort keys %{ $rec->{members} }], [qw(a b c)], 'three members';
    is_deeply $rec->{members}{c}, { session => $mc, seqs => [$sc] }, 'c with its seq';

    $mark = last_seq();
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R1', '--add', "a=$mc");
    is $rc, 2, 'adding a name already there exits 2';
    is $err, "teai: a is already in round R1\n", 'and names it';
    for my $bad ('x', '=x', "a=", "a=bad.id", "a.b=$ma") {
        ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R1', '--add', $bad);
        is $rc, 2, "member '$bad' exits 2";
        is $err, "teai: invalid member '$bad': give NAME=SESSION\n", 'and says how to give it';
    }
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R1', '--add', "e=$md", "e=$mx");
    is $rc, 2, 'a name given twice exits 2';
    is $err, "teai: member e is given twice\n", 'and names it';
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R1', '--add', '--brief', '-', "e=$md");
    is $rc, 2, '--add takes no --brief';
    like $err, qr/\Ateai: usage: teai round start --thread T \[--brief FILE\|-\] \[--add\] \[--project P\] NAME=SESSION\.\.\.\n\z/,
        'usage';
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R9', '--add', "e=$md");
    is $rc, 1, '--add to a missing round exits 1';
    is $err, "teai: no round R9 in project P\n", 'and names it';
    ($rc, $out, $err) = teai({ %$le, TEAI_SESSION => $ma }, 'round', 'start', '--thread', 'R1', '--add', "e=$md");
    is $rc, 2, '--add by another session exits 2';
    is $err, "teai: round R1 is led by $l; run this as that session\n", 'and names the lead';
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'bad.t', "e=$md");
    is $rc, 2, 'invalid thread exits 2';
    is $err, "teai: invalid thread 'bad.t'\n", 'and names it';
    my %nos = %$le;
    delete $nos{TEAI_SESSION};
    ($rc, $out, $err) = teai({ %nos, STDIN => 'x' }, 'round', 'start', '--thread', 'R9', "a=$ma");
    is $rc, 2, 'no TEAI_SESSION exits 2';
    like $err, qr/\Ateai: no session: /, 'and says so';
    my $nofile = $srv->dir . '/no-such-brief';
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R9', '--brief', $nofile, "a=$ma");
    is $rc, 3, 'a brief file that cannot be read exits 3';
    is $err, "teai: cannot read $nofile: No such file or directory\n", 'and names it';
    is last_seq(), $mark, 'refusals send nothing';
}

{
    my $tmp = tempdir(CLEANUP => 1);
    my $cwd = Cwd::getcwd();
    chdir $tmp or die "$tmp: $!";
    local $ENV{TEAI_SESSION} = $l;
    delete local $ENV{TEAI_PROJECT};
    for my $cmd (['start', '--thread', 'R9', "a=$ma"], ['status', 'R1'], ['collect', 'R1'], ['list'], ['resend', 'R1', 'a']) {
        my ($rc, $err) = run_capture('round', @$cmd);
        is $rc, 2, "round $cmd->[0] without a project exits 2";
        is $err, "teai: no project: add --project P, or set TEAI_PROJECT or .teai/id\n", 'and says how to give one';
    }
    my ($rc, $err) = run_capture('round', 'list', '--project', 'bad.p');
    is $rc, 2, 'an invalid --project exits 2';
    is $err, "teai: invalid project id 'bad.p'\n", 'and names it';
    chdir $cwd or die "$cwd: $!";
}

{
    ($rc, $out, $err) = teai($base, 'help');
    like $out, qr/\bround\b/, 'help lists round';
    for my $args ([], ['bogus']) {
        ($rc, $out, $err) = teai($base, 'round', @$args);
        is $rc, 2, "round @$args: usage";
        is $err, "teai: usage: teai round <start --thread T [--brief FILE|-] [--add] [--project P] NAME=SESSION...|status T [--project P] [--json]|collect T [--wait S] [--ack] [--project P] [--json]|list [--project P] [--json]|resend T [--project P] NAME...>\n", 'names the subcommands';
    }
}

{
    ($rc, $out, $err) = teai($le, 'session', 'rm', '--force', $md);
    is $rc, 0, 'd removed' or diag $err;
    $mark = last_seq();
    ($rc, $out, $err) = teai({ %$le, STDIN => 'x' }, 'round', 'start', '--thread', 'R8', "a=$ma", "d=$md");
    is $rc, 2, 'a removed member exits 2';
    is $err, "teai: member d: session $md was removed\n", 'and names it';
    is last_seq(), $mark, 'nothing sent';
    is record_of('P', 'R8'), undef, 'no record';

    my $ghost = 'codex-zzzzzzzzz0';
    ($rc, $out, $err) = teai({ %$le, STDIN => 'w' }, 'round', 'start', '--thread', 'W1', '--project', 'W', "e=$ghost");
    is $rc, 0, 'a member without an inbox' or diag $err;
    like $out, qr/\Ae \Q$ghost\E \d+\n\z/, 'still gets its brief';
    is $err, "teai: member e: session $ghost has no inbox yet; the brief waits until it is created\n", 'with a warning';
    is_deeply [keys %{ record_of('W', 'W1')->{members} }], ['e'], 'the round is in the given project';
}

{
    my $bare = TempNats->start;
    my $benv = $bare->env(TEAI_SESSION => $l, TEAI_PROJECT => 'P');
    ($rc, $out, $err) = teai($benv, 'init');
    is $rc, 0, 'bare hub: init' or diag $err;
    my ($port) = $bare->url =~ /:(\d+)\z/;
    my $bb = App::teai::Bus->new(url => $bare->url, host => '127.0.0.1', port => $port);
    $bb->await(sub ($done) { $bb->js->stream_delete("KV_$_", $done) }) for qw(teai_rounds teai_leads);
    my $bmark = $bb->await(sub ($done) { $bb->js->stream_info('TEAI', $done) })->{state}{last_seq};
    my $hint = "teai: the hub has no teai_rounds bucket: run teai init\n";
    ($rc, $out, $err) = teai({ %$benv, STDIN => 'b' }, 'round', 'start', '--thread', 'R1', "a=$ma");
    is $rc, 3, 'a hub 0.07 initialised: round start exits 3';
    is $err, $hint, 'with the init hint';
    is $bb->await(sub ($done) { $bb->js->stream_info('TEAI', $done) })->{state}{last_seq}, $bmark, 'nothing sent';
    for my $cmd (['status', 'R1'], ['collect', 'R1'], ['list'], ['resend', 'R1', 'a']) {
        ($rc, $out, $err) = teai($benv, 'round', @$cmd);
        is $rc, 3, "round $cmd->[0] on it exits 3";
        is $err, $hint, 'with the init hint';
    }
    $bb->nats->disconnect;
}

{
    my ($pa, $pb) = map { call('create_session', 'codex') } 1, 2;
    my $limited = qq({user: lead, password: l, permissions: {publish: {deny: ["teai.s.$pb.>"]}}});
    $srv->reload(conf => "authorization { users = [ $admin, $limited ] }");
    ($rc, $out, $err) = teai({ %$le, TEAI_USER => 'lead', TEAI_PASSWORD => 'l', TEAI_PROJECT => 'Z', STDIN => 'p' },
        'round', 'start', '--thread', 'R5', "a=$pa", "b=$pb");
    is $rc, 3, 'a brief the hub refuses: exit 3';
    my ($pseq) = $out =~ /\Aa \Q$pa\E (\d+)\n\z/;
    ok $pseq, 'the other brief is stored and printed' or diag $out;
    is $err, qq{teai: brief not sent to b: Permissions Violation for Publish to "teai.s.$pb.$l"\n}, 'names the member and the error';
    is_deeply record_of('Z', 'R5')->{members}, { a => { session => $pa, seqs => [$pseq] } }, 'the record lists a only';
    is info($pb)->{num_pending}, 0, 'b got nothing';
}

{
    call('publish', "teai.s.$l.$mx", { kind => 'reply', re => $sa + 0, thread => 'R1', body => 'not a member' });
    ($rc, $out, $err) = teai($le, 'round', 'status', 'R1');
    is $rc, 0, 'round status' or diag $err;
    is $out, "a $ma state=sent briefs=$sa reply=-\nb $mb state=sent briefs=$sb reply=-\nc $mc state=sent briefs=$sc reply=-\n",
        'all sent; a reply from a non-member does not count';

    $bg = teai_bg($base, 'exec', '--session', $ma, '--seq', $sa, '--wait', 20, '--',
        'sh', '-c', "until [ -e $rel ]; do sleep 0.1; done; echo a-answer");
    ok until_true(sub { state_of('P', 'R1', 'a')->{state} eq 'running' }), 'a runs while exec waits for the file';
    ($rc, $out, $err) = teai($le, 'round', 'status', 'R1');
    like $out, qr/^a \Q$ma\E state=running briefs=$sa reply=-$/m, 'state=running';
    open my $f, '>', $rel or die "$rel: $!";
    close $f;
    ($rc, $out, $err) = $bg->wait(30);
    undef $bg;
    is $rc, 0, 'exec replied' or diag $err;
    $ra = call('latest_seq', $l);
    ($rc, $out, $err) = teai($le, 'round', 'status', 'R1');
    like $out, qr/^a \Q$ma\E state=replied briefs=$sa reply=$ra$/m, 'state=replied with the reply seq';

    ($rc, $out, $err) = teai(env(TEAI_SESSION => $mb), 'inbox');
    like $out, qr/\A--- #$sb /, 'b reads its brief' or diag $err;
    ok until_true(sub { state_of('P', 'R1', 'b')->{state} eq 'taken' }, 5), 'b: taken';
    ($rc, $out, $err) = teai($le, 'session', 'rm', '--force', $mc);
    is $rc, 0, 'c removed' or diag $err;
    ($rc, $out, $err) = teai($le, 'round', 'status', 'R1', '--json');
    is $rc, 0, 'status --json' or diag $err;
    my $st = lines($out);
    is_deeply [map { [sort keys %$_] } @$st], [([qw(briefs name reply session state)]) x 3], 'one object per member';
    is_deeply [map { [@$_{qw(name session state reply)}] } @$st],
        [['a', $ma, 'replied', $ra], ['b', $mb, 'taken', undef], ['c', $mc, 'gone', undef]], 'replied, taken, gone';
    is_deeply [map { $_->{briefs} } @$st], [[$sa], [$sb], [$sc]], 'briefs';

    ($rc, $out, $err) = teai($le, 'round', 'resend', 'R1', 'b');
    is $rc, 0, 'resend' or diag $err;
    my ($sb2) = $out =~ /\Ab \Q$mb\E (\d+)\n\z/ or diag $out;
    is_deeply record_of('P', 'R1')->{members}{b}{seqs}, [$sb, $sb2], 'the new seq is appended';
    is call('message', $sb2)->{body}, $brief, 'the same brief';
    is state_of('P', 'R1', 'b')->{state}, 'sent', 'b: sent again';
    ($rc, $out, $err) = teai(env(TEAI_SESSION => $mb), 'reply', $sb, 'b-old');
    $rb = seq_of($out) or diag $err;
    ($rc, $out, $err) = teai($le, 'round', 'status', 'R1');
    like $out, qr/^b \Q$mb\E state=replied briefs=$sb,$sb2 reply=$rb$/m, 'a reply to the older brief counts';

    ($rc, $out, $err) = teai(env(TEAI_SESSION => $ma, TEAI_PROJECT => 'P'), 'round', 'resend', 'R1', 'b');
    is $rc, 2, 'resend by another session exits 2';
    is $err, "teai: round R1 is led by $l; run this as that session\n", 'and names the lead';
    ($rc, $out, $err) = teai($le, 'round', 'resend', 'R1', 'zz');
    is $rc, 2, 'resend to a non-member exits 2';
    is $err, "teai: no member zz in round R1\n", 'and names it';
    ($rc, $out, $err) = teai($le, 'round', 'resend', 'R1', 'b', 'a', 'b');
    is $rc, 2, 'resend with a name given twice exits 2';
    is $err, "teai: member b is given twice\n", 'and names it';
    ($rc, $out, $err) = teai($le, 'round', 'resend', 'R1', 'c');
    is $rc, 2, 'resend to a removed member exits 2';
    is $err, "teai: member c: session $mc was removed\n", 'and names it';
    ($rc, $out, $err) = teai($le, 'round', 'status', 'R9');
    is $rc, 1, 'status of a missing round exits 1';
    is $err, "teai: no round R9 in project P\n", 'and names it';
}

{
    my $file = $srv->dir . '/brief2.md';
    open my $f, '>', $file or die "$file: $!";
    print $f "Round two\n";
    close $f;
    ($rc, $out, $err) = teai($le, 'round', 'start', '--thread', 'R2', '--brief', $file, "a=$ma", "b=$mb");
    is $rc, 0, 'R2 from a brief file' or diag $err;
    my ($a2, $b2) = $out =~ /\Aa \Q$ma\E (\d+)\nb \Q$mb\E (\d+)\n\z/ or diag $out;
    is call('message', $a2)->{body}, "Round two\n", 'the file is the brief';
    ($rc, $out, $err) = teai($base, 'exec', '--session', $ma, '--seq', $a2, '--wait', 20, '--', 'sh', '-c', 'echo a2');
    is $rc, 0, 'a answers R2' or diag $err;
    my $ra2 = call('latest_seq', $l);
    my $held = info($l);
    ($rc, $out, $err) = teai($le, 'round', 'collect', 'R2', '--wait', 0);
    is $rc, 1, 'collect with b missing exits 1';
    is $err, "teai: no reply yet from b\n", 'names b';
    like $out, qr/\A--- #$ra2 \S+ \Q$ma\E -> \Q$l\E reply re=$a2 thread=R2 status=\{[^\n]*\}\na2\n\z/, "prints a's reply";
    is_deeply [@{ info($l) }{qw(num_pending num_ack_pending)}], [@$held{qw(num_pending num_ack_pending)}],
        "the lead's inbox is untouched";

    my $before = scans();
    my $t0 = time;
    $bg = teai_bg($le, 'round', 'collect', 'R2', '--wait', 5);
    ok until_true(sub { scans() > $before }, 5), 'collect reads the stream';
    ($rc, $out, $err) = teai(env(TEAI_SESSION => $mb), 'reply', $b2, 'b2');
    my $rb2 = seq_of($out) or diag $err;
    ($rc, $out, $err) = $bg->wait(10);
    undef $bg;
    my $took = time - $t0;
    is $rc, 0, 'a reply that arrives while collect waits completes it' or diag $err;
    cmp_ok $took, '<', 6, 'without waiting out --wait';
    is_deeply [$out =~ /^--- #(\d+) /mg], [$ra2, $rb2], 'both replies, a then b';

    ($rc, $out, $err) = teai($le, 'round', 'collect', 'R2', '--json');
    is $rc, 0, 'collect --json' or diag $err;
    is_deeply [map { [@$_{qw(seq from kind re thread)}] } @{ lines($out) }],
        [[$ra2, $ma, 'reply', $a2, 'R2'], [$rb2, $mb, 'reply', $b2, 'R2']], 'one JSON line per reply';

    ($rc, $out, $err) = teai(env(TEAI_SESSION => $mx), 'send', "session:$l", 'unrelated');
    my $un = seq_of($out) or diag $err;
    ($rc, $out, $err) = teai(env(TEAI_SESSION => $ma, TEAI_PROJECT => 'P'), 'round', 'collect', 'R2', '--ack');
    is $rc, 2, '--ack by another session exits 2';
    is $err, "teai: round R2 is led by $l; run this as that session\n", 'and names the lead';
    ($rc, $out, $err) = teai($le, 'round', 'collect', 'R2', '--ack');
    is $rc, 0, '--ack by the lead' or diag $err;
    is_deeply [$out =~ /^--- #(\d+) /mg], [$ra2, $rb2], 'prints the replies';
    ($rc, $out, $err) = teai($le, 'inbox', '--json');
    my %left = map { $_->{seq} => 1 } @{ lines($out) };
    ok !$left{$ra2} && !$left{$rb2}, "the replies left the lead's inbox";
    ok $left{$un}, 'unrelated mail stayed';
    ok $left{$ra} && $left{$rb}, 'the replies of R1 stayed';
}

{
    ($rc, $out, $err) = teai({ %$le, STDIN => 'q' }, 'round', 'start', '--thread', 'R3', '--project', 'Q', "a=$ma");
    is $rc, 0, 'R3 in project Q' or diag $err;
    ($rc, $out, $err) = teai($le, 'round', 'list');
    is $rc, 0, 'round list' or diag $err;
    like $out, qr/\AR1 lead=\Q$l\E members=3 created=\S+Z\nR2 lead=\Q$l\E members=2 created=\S+Z\n\z/, 'the rounds of P, oldest first';
    ($rc, $out, $err) = teai($le, 'round', 'list', '--project', 'Q', '--json');
    is $rc, 0, 'round list --project Q --json' or diag $err;
    my $r = lines($out);
    is scalar @$r, 1, 'one round';
    is_deeply [@{ $r->[0] }{qw(thread project lead)}], ['R3', 'Q', $l], 'R3 as its record';
    is_deeply [sort keys %{ $r->[0] }], [qw(brief created lead members project thread)], 'with every key';
}

{
    my $se = { %$le, TEAI_PROJECT => 'S' };
    my $ae = env(TEAI_SESSION => $ma);
    ($rc, $out, $err) = teai({ %$se, STDIN => 'r4' }, 'round', 'start', '--thread', 'R4', "a=$ma");
    is $rc, 0, 'R4 in project S' or diag $err;
    my ($s4) = $out =~ /\Aa \Q$ma\E (\d+)\n\z/;
    my @r4 = map { seq_of((teai($ae, 'reply', $s4, $_))[1]) } 'first', 'second';
    ok $r4[0] && $r4[1], 'two replies to the same brief';
    ($rc, $out, $err) = teai($se, 'round', 'collect', 'R4', '--json');
    is $rc, 0, 'collect R4' or diag $err;
    is_deeply [map { [@$_{qw(seq body)}] } @{ lines($out) }], [[$r4[1], 'second']], 'the newest counted reply wins';
    {
        my $held = App::teai::Config::reader_lock($l, 1) or die "reader lock of $l is taken\n";
        ($rc, $out, $err) = teai($se, 'round', 'collect', 'R4', '--ack');
        is $rc, 4, "--ack while another process reads the lead's inbox exits 4";
        is $err, "teai: session $l is being read by another process\n", 'and says so';
    }
    ($rc, $out, $err) = teai($se, 'round', 'collect', 'R4', '--ack');
    is $rc, 0, '--ack' or diag $err;
    ($rc, $out, $err) = teai($le, 'inbox', '--json');
    my %left = map { $_->{seq} => 1 } @{ lines($out) };
    ok !$left{ $r4[0] } && !$left{ $r4[1] }, 'acks the superseded counted reply too';

    ($rc, $out, $err) = teai({ %$se, STDIN => 'r7' }, 'round', 'start', '--thread', 'R7', "a=$ma", "b=$mb");
    my ($a7, $b7) = $out =~ /\Aa \Q$ma\E (\d+)\nb \Q$mb\E (\d+)\n\z/ or diag $out . $err;
    ($rc, $out, $err) = teai($se, 'round', 'resend', 'R7', 'b');
    my ($b7x) = $out =~ /\Ab \Q$mb\E (\d+)\n\z/ or diag $out . $err;
    delete_msg($_) for grep { defined } $a7, $b7;
    ($rc, $out, $err) = teai($se, 'round', 'start', '--thread', 'R7', '--add', "c=$mx");
    is $rc, 0, '--add once the first briefs left the stream' or diag $err;
    my ($c7) = $out =~ /\Ac \Q$mx\E (\d+)\n\z/;
    is $c7 && call('message', $c7)->{body}, 'r7', 'reads the re-sent copy';
    delete_msg($_) for grep { defined } $b7x, $c7;
    $mark = last_seq();
    for my $cmd (['resend', 'R7', 'a'], ['start', '--thread', 'R7', '--add', "d=$mx"]) {
        ($rc, $out, $err) = teai($se, 'round', @$cmd);
        is $rc, 3, "$cmd->[0] once no copy of the brief is left exits 3";
        is $err, "teai: the brief of round R7 is not in the stream any more\n", 'and says so';
    }
    is last_seq(), $mark, 'nothing sent';

    call('kv_put', 'teai_rounds', 'S.BAD', '{"thread":"BAD"}');
    ($rc, $out, $err) = teai($se, 'round', 'status', 'BAD');
    is $rc, 3, 'a malformed record exits 3';
    is $err, "teai: the record of round BAD in project S is malformed\n", 'and says so';
    ($rc, $out, $err) = teai($se, 'round', 'list');
    is $rc, 0, 'list with a malformed record' or diag $err;
    is_deeply [$out =~ /^(\S+) /mg], [qw(R4 R7)], 'leaves it out';

    my $l2 = call('create_session', 'claude');
    my $l2e = { %$se, TEAI_SESSION => $l2 };
    ($rc, $out, $err) = teai({ %$l2e, STDIN => 'r6' }, 'round', 'start', '--thread', 'R6', "a=$ma");
    my ($s6) = $out =~ /\Aa \Q$ma\E (\d+)\n\z/ or diag $out . $err;
    teai($ae, 'reply', $s6, 'r6 answer');
    ($rc, $out, $err) = teai($le, 'session', 'rm', '--force', $l2);
    is $rc, 0, 'the lead of R6 removed' or diag $err;
    my $gone = "teai: session $l2 was removed: run teai join for a new one\n";
    ($rc, $out, $err) = teai($l2e, 'round', 'collect', 'R6', '--ack');
    is $rc, 2, '--ack by a removed lead exits 2';
    is $err, $gone, 'with the removed-session text';
    my $orig = \&App::teai::Bus::removed;
    my $asked = 0;
    {
        no warnings 'redefine';
        local *App::teai::Bus::removed = sub ($self, @a) { $asked++ ? $orig->($self, @a) : $a[-1]->(0) };
        my $ok = eval { round('collect', 'S', 'R6', ack => $l2); 1 };
        my $e = $@;
        ok !$ok && $asked > 1, 'removed after the check: the read of the inbox finds it';
        is ref $e && App::teai::Err::code($e), 2, 'still code 2';
        is ref $e && App::teai::Err::msg($e), "session $l2 was removed: run teai join for a new one", 'with that text';
    }
}

{
    my $r = round('start', project => 'C', thread => 'K1', lead => $l, body => 'cas', members => [['a', $ma]]);
    is_deeply [map { $_->{name} } @{ $r->{sent} }], ['a'], 'in-process start';
    is_deeply [@$r{qw(failed warnings)}], [[], []], 'nothing failed, no warning';
    my $orig = \&App::teai::Bus::kv_update;
    my $calls = 0;
    {
        no warnings 'redefine';
        local *App::teai::Bus::kv_update = sub ($self, $bucket, $key, $value, $rev, $cb) {
            return $orig->($self, $bucket, $key, $value, $rev, $cb) if $calls++;
            $self->kv_get($bucket, $key, sub ($v, @) {
                my $other = $json->decode($v);
                $other->{members}{y} = { session => $mx, seqs => [1] };
                $orig->($self, $bucket, $key, $json->encode($other), $rev, sub (@) {
                    $orig->($self, $bucket, $key, $value, $rev, $cb);
                });
            });
        };
        $r = eval { round('start', project => 'C', thread => 'K1', lead => $l, add => 1, members => [['z', $mb]]) };
        ok $r, 'start --add after a concurrent change' or diag ref $@ ? App::teai::Err::msg($@) : $@;
    }
    is $calls, 2, 'a concurrent change: one conflict, one more try';
    is_deeply [sort keys %{ record_of('C', 'K1')->{members} }], [qw(a y z)], 'start --add still records both members';

    $calls = 0;
    {
        no warnings 'redefine';
        local *App::teai::Bus::kv_update = sub ($self, $bucket, $key, $value, $rev, $cb) {
            $calls++;
            $cb->(undef, 'wrong last sequence: 1');
        };
        my $ok = eval { round('start', project => 'C', thread => 'K1', lead => $l, add => 1, members => [['w', $mb]]); 1 };
        my $e = $@;
        ok !$ok, 'a record that keeps changing fails';
        is $calls, 3, 'after 3 tries';
        is ref $e && App::teai::Err::code($e), 3, 'with code 3';
        like ref $e && App::teai::Err::msg($e), qr/\Around K1 not recorded: wrong last sequence/, 'saying it was not recorded';
        is_deeply [map { $_->{name} } @{ (ref $e && $e->{result} || {})->{sent} // [] }], ['w'], 'with the briefs sent';
    }
    ok !record_of('C', 'K1')->{members}{w}, 'w is not recorded';
}

{
    my $file = $srv->dir . '/brief-k3.md';
    open my $f, '>', $file or die "$file: $!";
    print $f "k3\n";
    close $f;
    my $orig = \&App::teai::Bus::kv_create;
    my ($rc, $out, $err);
    {
        no warnings 'redefine';
        local *App::teai::Bus::kv_create = sub ($self, $bucket, $key, $value, $cb) {
            my $other = $json->decode($value);
            $other->{lead} = $mx;
            $orig->($self, $bucket, $key, $json->encode($other), sub (@) { $orig->($self, $bucket, $key, $value, $cb) });
        };
        local $ENV{TEAI_SESSION} = $l;
        ($rc, $out, $err) = in_process('round', 'start', '--thread', 'K3', '--project', 'C', '--brief', $file, "a=$ma");
    }
    is $rc, 3, 'a round created by another start between send and write: exit 3';
    like $out, qr/\Aa \Q$ma\E \d+\n\z/, 'the brief sent is printed';
    is $err, "teai: round K3 not recorded: another start created it meanwhile\n", 'not recorded, no --add hint';
    is record_of('C', 'K3')->{lead}, $mx, "the other start's record stays";
}

{
    my $before = scans();
    my $called = 0;
    my $h = App::teai::Round::collect($bus, 'C', 'K1', until => App::teai::Bus::now() + 20, sub (@) { $called++ });
    ok until_true(sub { scans() > $before }, 5), 'collect follows the stream';
    ok ref $h && $h->can('cancel'), 'collect returns a handle';
    $h->cancel if ref $h && $h->can('cancel');
    pump(1);
    is $called, 0, 'a cancelled collect calls back nothing';
    ok until_true(sub { scans() == $before }, 5), 'and its scan consumer is deleted';
}

{
    my $orig = \&App::teai::Bus::scan;
    my (@held, $h);
    my ($scans, $called) = (0, 0);
    {
        no warnings 'redefine';
        local *App::teai::Bus::scan = sub ($self, %o) {
            $scans++;
            my $done = $o{done};
            $orig->($self, %o, done => sub (@r) { push @held, sub { $done->(@r) } });
        };
        $h = App::teai::Round::collect($bus, 'C', 'K1', until => App::teai::Bus::now() + 20, sub (@) { $called++ });
        my $t = time + 10;
        pump(0.05) until @held || time > $t;
        is scalar @held, 1, 'phase 1 has read the stream and is about to start phase 2';
        $h->cancel;
        ok eval { $_->() for splice @held; 1 }, 'its end, run after the cancel, does nothing' or diag $@;
        pump(0.5);
    }
    is $scans, 1, 'no second phase starts';
    is $called, 0, 'and nothing is called back';
}

{
    my $st = round('status', 'P', 'R1');
    my $co = round('collect', 'P', 'R1');
    ok scalar @{ $co->{replies} }, 'R1 has replies';
    is_deeply [ map { $_->{seq} } @{ $st->{replies} // [] } ], [ map { $_->{seq} } @{ $co->{replies} } ],
        'status gives the replies collect gives';
    my $orig = \&App::teai::Bus::scan;
    my (@held, $called);
    $called = 0;
    no warnings 'redefine';
    local *App::teai::Bus::scan = sub ($self, %o) {
        my $done = $o{done};
        $orig->($self, %o, done => sub (@r) { push @held, sub { $done->(@r) } });
    };
    my $h = App::teai::Round::status($bus, 'P', 'R1', sub (@) { $called++ });
    ok ref $h && $h->can('cancel'), 'status returns a handle';
    my $t = time + 10;
    pump(0.05) until @held || time > $t;
    is scalar @held, 1, 'its scan has read the stream';
    $h->cancel if ref $h && $h->can('cancel');
    ok eval { $_->() for splice @held; 1 }, 'its end, run after the cancel, does nothing' or diag $@;
    pump(0.3);
    is $called, 0, 'a cancelled status calls back nothing';
}

{
    my $key = 'P.Unread';
    call('kv_put', 'teai_rounds', $key, 'x');
    my $get = \&App::teai::Bus::kv_get;
    no warnings 'redefine';
    local *App::teai::Bus::kv_get = sub ($self, $bucket, $k, $cb) {
        return $cb->(undef, 'get failed') if $bucket eq 'teai_rounds' && $k eq $key;
        $self->$get($bucket, $k, $cb);
    };
    my $ok = eval { round('list', 'P'); 1 };
    my $e = $@;
    ok !$ok, 'a round record that cannot be read fails list';
    is ref $e && App::teai::Err::code($e), 3, 'with code 3';
    is ref $e && App::teai::Err::msg($e), "cannot read $key: get failed", 'naming the key';
    local $ENV{TEAI_PROJECT} = 'P';
    ($rc, $out, $err) = in_process('round', 'list');
    is $rc, 3, 'round list exits 3' or diag $err;
    is $out, '', 'no incomplete list';
    is $err, "teai: cannot read $key: get failed\n", 'the error names the key';
}
call('kv_delete', 'teai_rounds', 'P.Unread');

{
    for my $method (qw(status collect)) {
        my $stopped = 0;
        no warnings 'redefine';
        local *App::teai::Round::_replies = sub ($bus, $rec, $until, $label, $cb) {
            EV::once undef, 0, 0, sub { $cb->(undef, 'replies failed') } if $method eq 'collect';
            return sub { $stopped++ };
        };
        local *App::teai::Presence::list = sub ($bus, $cb) { $cb->(undef, 'presence failed') };
        my $ok = eval { round($method, 'P', 'R1'); 1 };
        my $e = $@;
        ok !$ok, "$method reports the task failure";
        is ref $e && App::teai::Err::code($e), 3, 'with code 3';
        is $stopped, 1, "$method stops the outstanding replies task on failure";
    }
}

{
    my @seqs = map { call('publish', App::teai::Wire::session_subject($l, $ma), { kind => 'msg', body => $_ }) }
        qw(scan-first scan-second);
    my $b = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 1);
    my %orig = map { $_ => EV::Nats::JetStream->can($_) } qw(stream_info consumer_create consumer_info fetch);
    for my $method (qw(stream_info consumer_create consumer_info fetch)) {
        for my $croak (0, 1, 2) {
            my ($failed, $fetches, @got) = (0, 0);
            my $fail = sub ($cb) {
                $failed++;
                die "not connected\n" if $croak == 1;
                $cb->(undef, $croak == 2 ? 'fetch failed: NATS/1.0 409 Server Shutdown' : 'disconnected');
            };
            no warnings 'redefine';
            local *EV::Nats::JetStream::stream_info = sub ($js, $stream, $cb) {
                return $fail->($cb) if $method eq 'stream_info' && !$failed;
                $orig{stream_info}->($js, $stream, $cb);
            };
            local *EV::Nats::JetStream::consumer_create = sub ($js, $stream, $cfg, $cb) {
                return $fail->($cb) if $method eq 'consumer_create' && !$failed;
                $orig{consumer_create}->($js, $stream, $cfg, $cb);
            };
            local *EV::Nats::JetStream::consumer_info = sub ($js, $stream, $name, $cb) {
                return $fail->($cb) if $method eq 'consumer_info' && !$failed;
                $orig{consumer_info}->($js, $stream, $name, $cb);
            };
            local *EV::Nats::JetStream::fetch = sub ($js, $stream, $name, $req, $cb) {
                $fetches++;
                return $fail->($cb) if $method eq 'fetch' && $fetches == 2;
                return $cb->([]) if $method eq 'consumer_info' && $fetches == 2;
                $orig{fetch}->($js, $stream, $name, { %$req, batch => 1 }, $cb);
            };
            my $n = eval { $b->await(sub ($done) {
                $b->scan(from => $seqs[0], filter => App::teai::Wire::session_subject($l, $ma),
                    follow => $croak == 2 ? 'forever' : App::teai::Bus::now() + 2,
                    record => sub ($r) { push @got, $r->{seq}; @got == 2 }, done => $done);
            }) };
            my $e = $@;
            is $e, '', "scan survives $method " . (qw(disconnect croak shutdown))[$croak];
            is $failed, 1, 'the lost connection was injected';
            is $n, 2, 'both records counted';
            is_deeply \@got, \@seqs, 'resumes without skipping or repeating records';
        }
    }
    for my $case (
        ['without follow', 1, undef, 'disconnected'],
        ['without reconnect', 0, App::teai::Bus::now() + 2, 'disconnected'],
        ['after the deadline', 1, App::teai::Bus::now() - 1, 'disconnected'],
        ['ordinary error', 1, App::teai::Bus::now() + 2, 'request timeout'],
    ) {
        my ($label, $reconnect, $follow, $error) = @$case;
        my $fetches = 0;
        $b->nats->reconnect($reconnect);
        no warnings 'redefine';
        local *EV::Nats::JetStream::fetch = sub ($js, $stream, $name, $req, $cb) {
            return $cb->(undef, $error) unless $fetches++;
            $orig{fetch}->($js, $stream, $name, $req, $cb);
        };
        my $ok = eval { $b->await(sub ($done) {
            $b->scan(from => $seqs[0], (defined $follow ? (follow => $follow) : ()),
                record => sub ($r) { 1 }, done => $done);
        }); 1 };
        my $e = $@;
        ok !$ok, "scan $label still fails";
        is ref $e && App::teai::Err::msg($e), $error, 'with the original error';
        is $fetches, 1, 'without retrying';
    }
    $b->nats->disconnect;
}

done_testing;
