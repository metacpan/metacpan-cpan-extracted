use v5.36;
use lib 't/lib';
use Test::More 0.96;
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use File::Basename qw(basename);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
use Time::HiRes qw(time sleep);
use TempNats ();

plan skip_all => 'set TEAI_MULTIHOST=1 to run the Podman hosts' unless ($ENV{TEAI_MULTIHOST} // '') eq '1';
my $podman = TempNats::executable('podman') or plan skip_all => 'no podman';
my $openssl = TempNats::executable('openssl') or plan skip_all => 'no openssl';

my ($dir, $network, @containers, @background);
END {
    local $?;
    local @SIG{qw(INT TERM HUP)} = ('IGNORE') x 3;
    if (@containers) {
        my ($rc, $out, $err) = podman_bg('rm', '--force', '--ignore', '--time', 1, @containers)->wait(20);
        warn "removing test containers: $out$err\n" unless defined $rc && $rc == 0;
    }
    $_->wait(5) for @background;
    if (defined $network) {
        my ($rc, $out, $err) = podman_bg('network', 'rm', $network)->wait(15);
        warn "removing test network: $out$err\n" unless defined $rc && $rc == 0;
    }
    remove_tree($dir) if defined $dir;
}
for my $signal (qw(INT TERM HUP)) {
    $SIG{$signal} = sub ($sig) { die "interrupted by SIG$sig\n" };
}

sub podman_bg (@args) { TempNats::Proc->spawn_command(\%ENV, $podman, @args) }

sub output ($label, $result) {
    my ($rc, $out, $err) = @$result;
    die "$label (exit " . ($rc // 'timeout') . "): $out$err\n" unless defined $rc && $rc == 0;
    return $out;
}

sub podman (@args) { output("podman @args", [podman_bg(@args)->wait(30)]) }

sub put_file ($path, $bytes) {
    open my $fh, '>', $path or die "$path: $!";
    print $fh $bytes;
    close $fh or die "$path: $!";
}

sub prereqs ($root) {
    require ExtUtils::MakeMaker;
    my %meta;
    {
        no warnings qw(redefine once);
        local *ExtUtils::MakeMaker::WriteMakefile = sub (%args) { %meta = %args; 1 };
        do "$root/Makefile.PL" or die "read Makefile.PL: " . ($@ || $!);
    }
    my $cpanfile = '';
    for my $phase (['PREREQ_PM', 'runtime'], ['TEST_REQUIRES', 'test'],
                   ['BUILD_REQUIRES', 'build'], ['CONFIGURE_REQUIRES', 'configure']) {
        my ($field, $name) = @$phase;
        my $modules = $meta{$field} or next;
        $cpanfile .= "on '$name' => sub {\n" unless $name eq 'runtime';
        $cpanfile .= "requires '$_', '$modules->{$_}';\n" for sort keys %$modules;
        $cpanfile .= "};\n" unless $name eq 'runtime';
    }
    return $cpanfile;
}

sub image ($root) {
    my $tag = 'localhost/teai-xt:5.36';
    my $context = "$dir/build";
    make_path($context);
    my $containerfile = do {
        open my $fh, '<', "$root/xt/multihost/Containerfile" or die "Containerfile: $!";
        local $/;
        <$fh>;
    };
    my $cpanfile = prereqs($root);
    my $label = 'io.github.vividsnow.teai-xt.inputs';
    my $fingerprint = sha256_hex($containerfile, "\0", $cpanfile);
    my ($rc) = podman_bg('image', 'exists', $tag)->wait(15);
    die "podman image exists failed\n" unless defined $rc && ($rc == 0 || $rc == 1);
    if ($rc == 0) {
        my $cached = podman('image', 'inspect', '--format', '{{index .Labels "' . $label . '"}}', $tag);
        return $tag if $cached eq "$fingerprint\n";
    }
    put_file("$context/Containerfile", $containerfile);
    put_file("$context/cpanfile", $cpanfile);
    diag "building $tag";
    output('podman build', [podman_bg('build', '--force-rm', '--label', "$label=$fingerprint",
        '--tag', $tag, $context)->wait(900)]);
    return $tag;
}

sub eventually ($check, $seconds = 12) {
    my $deadline = time + $seconds;
    do {
        my $result = $check->();
        return $result if $result;
        sleep 0.2;
    } while (time < $deadline);
    return undef;
}

my %host;
sub teai_cmd ($site, $session, @args) {
    return ('exec', '-i', (defined $session ? ('--env', "TEAI_SESSION=$session") : ()),
        $host{$site}, 'perl', '-I/src/lib', '/src/bin/teai', @args);
}

sub teai ($site, $session, @args) {
    return output("$site teai @args", [podman_bg(teai_cmd($site, $session, @args))->wait(25)]);
}

sub join_session ($site, @args) {
    my $out = teai($site, undef, 'join', @args);
    my ($id) = $out =~ /\Aexport TEAI_SESSION=([a-z]+-[a-z0-9]{10})\n\z/;
    defined $id or die "$site join did not return a session: $out";
    return $id;
}

sub sequence ($out) {
    my ($seq) = $out =~ /\A([1-9]\d*)\n\z/;
    defined $seq or die "expected a sequence: $out";
    return $seq;
}

sub rows ($out, @fields) { return [map { [@{decode_json($_)}{@fields}] } split /\n/, $out] }

sub probe ($site, @args) {
    my $code = <<'PERL';
use v5.36;
my ($method, @args) = @ARGV;
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() });
my $result = $bus->await(sub ($done) {
    $bus->$method(@args, sub ($value, $err = undef, $failed = {}) {
        $done->($value, $err // (keys %$failed ? 'incomplete KV read' : undef));
    });
});
print encode_json($result);
PERL
    return decode_json(podman('exec', $host{$site}, 'perl', '-I/src/lib', '-MApp::teai::Bus',
        '-MApp::teai::Config', '-MJSON::PP', '-e', $code, @args));
}

sub presence_keys ($pattern) {
    my $entries = probe('A', 'kv_entries', 'teai_peers');
    return [sort grep { /$pattern/ } keys %$entries];
}

sub start_teai ($site, $session, @args) {
    my $proc = podman_bg(teai_cmd($site, $session, @args));
    push @background, $proc;
    return $proc;
}

sub finish ($proc, $secs) {
    my @result = $proc->wait($secs);
    @background = grep { $_ != $proc } @background;
    return \@result;
}

podman('info', '--format', '{{.Host.Security.Rootless}}') eq "true\n" or die "run with rootless Podman\n";
my $root = abs_path('.');
$dir = tempdir('teai-xt-XXXXXXXX', TMPDIR => 1, CLEANUP => 0);
my $prefix = lc basename($dir);
my $hub = "$prefix-hub";
my ($tls, $wrong) = ("$dir/tls", "$dir/wrong");
make_path($tls, $wrong);
TempNats::make_tls($openssl, $tls, "DNS:$hub");
TempNats::make_ca($openssl, $wrong);
put_file("$tls/nats.conf", <<'NATS');
listen: "0.0.0.0:4222"
jetstream { store_dir: "/tmp/teai-js" }
max_payload: 4MB
tls { cert_file: "/tls/server.pem", key_file: "/tls/server.key" }
NATS
my $image = image($root);
podman('network', 'create', '--internal', $prefix);
$network = $prefix;
sub container ($name, $hostname, @args) {
    push @containers, $name;
    podman('run', '--detach', '--pull=never', '--name', $name, '--hostname', $hostname,
        '--network', $network, @args);
}

container($hub, $hub, '--log-driver', 'k8s-file', '--volume', "$tls:/tls:ro", '--entrypoint', '/usr/local/bin/nats-server',
    $image, '-c', '/tls/nats.conf');
sub hub_ready ($starts) {
    my $log;
    eventually(sub {
        my ($rc, $out, $err) = podman_bg('logs', $hub)->wait(5);
        $log = "$out$err";
        return defined $rc && $rc == 0 && scalar(() = $log =~ /Server is ready/g) >= $starts;
    }) or die "$hub did not become ready: $log\n";
}
hub_ready(1);

for my $site (qw(A B)) {
    my $hostname = 'host-' . lc $site;
    my $home = "/tmp/$hostname/home";
    my $run = "/tmp/$hostname/run";
    $host{$site} = "$prefix-$hostname";
    container($host{$site}, $hostname,
        '--volume', "$root:/src:ro", '--volume', "$tls/ca.pem:/run/teai-ca.pem:ro",
        '--volume', "$wrong/ca.pem:/run/teai-wrong-ca.pem:ro",
        '--env', "HOME=$home", '--env', "XDG_RUNTIME_DIR=$run",
        '--env', "XDG_CONFIG_HOME=$home/.config",
        '--env', "TEAI_URL=tls://$hub:4222", '--env', 'TEAI_TLS_CA=/run/teai-ca.pem',
        '--env', "TEAI_HOST=$site", '--env', 'TEAI_PROJECT=P', '--env', 'TEAI_TEST_PRESENCE_BEAT=0.5',
        '--workdir', '/tmp', '--entrypoint', '/bin/sh', $image, '-ec',
        'mkdir -p "$HOME" "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"; exec sleep infinity');
}
sub teai_ready ($site) {
    eventually(sub {
        my ($rc) = podman_bg('exec', $host{$site}, 'test', '-d', "/tmp/host-" . lc($site) . "/run")->wait(5);
        return defined $rc && $rc == 0;
    }) or die "client $site did not become ready\n";
}
teai_ready($_) for qw(A B);

like teai('A', undef, 'init'), qr/^stream TEAI ready$/m, 'A initializes the hub over TLS';
my $a = join_session('A', '--agent', 'claude', '--lead');
my $b = join_session('B', '--agent', 'codex');
isnt $a, $b, 'A and B join with distinct sessions';

my $msg = sequence(teai('A', $a, 'send', "session:$b", 'mail from A'));
my $out = teai('B', $b, 'inbox', '--json');
is_deeply rows($out, qw(seq from to kind body)), [[$msg, $a, $b, 'msg', 'mail from A']],
    'B reads the message sent by A';
my $reply = sequence(teai('B', $b, 'reply', $msg, 'reply from B'));
$out = teai('A', $a, 'inbox', '--re', $msg, '--json');
is_deeply rows($out, qw(seq from to kind re body)), [[$reply, $b, $a, 'reply', $msg, 'reply from B']],
    'A reads the reply from B by its original sequence';

my @shared = map { start_teai($_, $b, 'mcp') } qw(A B);
ok eventually(sub { teai('A', $a, 'who', '--project', 'P') =~ /^\Q$b\E .*\blive=mcp\(2\) host=A,B /m }),
    'who reports the same live session on hosts A and B, counting both servers';
$out = teai('A', $a, 'send', 'live:P', 'one live copy');
like $out, qr/\A[1-9]\d* \Q$b\E\n\z/, 'send live:P reports a single delivery to the shared session';
$out = teai('B', $b, 'inbox', '--json');
is_deeply rows($out, qw(from to via body)), [[$a, $b, 'live:P', 'one live copy']],
    'the shared inbox contains exactly one copy';
output('shared MCP exits', finish($_, 10)) for @shared;

my $victim = join_session('B', '--agent', 'kimi');
my $remote = start_teai('B', $victim, 'mcp');
my $key_pattern = qr/\AB\.\Q$victim\E\.([1-9]\d*)-\d+\z/;
my $keys = eventually(sub {
    my $keys = presence_keys($key_pattern);
    return @$keys ? $keys : undef;
});
ok $keys && @$keys == 1, 'the B process writes presence for the session to remove';
my ($pid) = (($keys // [])->[0] // '') =~ $key_pattern;
defined $pid or die "could not identify the B process\n";
my ($rc, undef, $err) = podman_bg(teai_cmd('A', $a, 'session', 'rm', $victim))->wait(20);
is $rc, 1, 'A cannot remove a session live on B without --force';
like $err, qr/\Ateai: session \Q$victim\E is in use .*add --force/m, 'removal refusal reports the session in use';
is teai('A', $a, 'session', 'rm', '--force', $victim), "removed $victim\n", 'A force-removes the session';
ok eventually(sub { !@{ presence_keys($key_pattern) } }), 'B clears its presence after forced removal';
sleep 1.5;
is_deeply presence_keys($key_pattern), [], 'B has published no further presence after several heartbeats';
my ($alive) = podman_bg('exec', $host{B}, 'sh', '-c', 'kill -0 "$1"', 'sh', $pid)->wait(10);
is $alive, 0, 'the B process is still alive';
output('removed session MCP exits', finish($remote, 10));

my $start = TempNats::Proc->spawn_command({ %ENV, STDIN => "round brief\n" }, $podman,
    teai_cmd('A', $a, 'round', 'start', '--thread', 'R1', "member=$b"));
$out = output('A starts round R1', [$start->wait(20)]);
my ($brief) = $out =~ /\Amember \Q$b\E ([1-9]\d*)\n\z/;
ok $brief, 'the round brief went to the B session';
defined $brief or die "no round brief sequence: $out";
teai('B', $b, 'exec', '--session', $b, '--seq', $brief, '--wait', 8, '--',
    'sh', '-c', 'printf "%s: " "$(hostname)"; cat');
$out = teai('A', $a, 'round', 'collect', 'R1', '--wait', 8, '--ack', '--json');
is_deeply rows($out, qw(from to kind re thread body)),
    [[$b, $a, 'reply', $brief, 'R1', "host-b: round brief\n"]], 'A collects the result of exec on host B';

my $reader = start_teai('B', $b, 'inbox', '--wait', 35, '--json');
ok eventually(sub { (probe('A', 'consumer_info', $b) // {})->{num_waiting} }),
    'B has a pending pull on the hub before restart';
podman('restart', '--time', 3, $hub);
hub_ready(2);
$msg = sequence(teai('A', $a, 'send', "session:$b", 'mail after restart'));
$out = output('B inbox survives the restart', finish($reader, 35));
is_deeply rows($out, qw(seq from to kind body)), [[$msg, $a, $b, 'msg', 'mail after restart']],
    'the waiting inbox on B receives mail sent after restart';

($rc, undef, $err) = podman_bg('exec', '--env', 'TEAI_TLS_CA=/run/teai-wrong-ca.pem',
    $host{B}, 'perl', '-I/src/lib', '/src/bin/teai', 'who')->wait(12);
is $rc, 3, 'B with a different CA exits 3';
like $err, qr/\Ateai: cannot connect to tls:\/\/\Q$hub\E:4222: .*certificate verify failed/m,
    'B reports the certificate verification failure';

done_testing;
