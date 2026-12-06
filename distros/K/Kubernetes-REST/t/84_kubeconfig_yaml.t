#!/usr/bin/env perl
# k88: kubeconfig files are read with YAML::PP instead of libyaml. YAML::PP's
# default schema (YAML 1.2 core) resolves far more than the old reader did,
# and it does so destructively: an unquoted 1.0 comes back as "1", 0644 as
# "644", 012345678901 (an AWS account id in an exec plugin's args) as
# "12345678901", and False/FALSE become false where the old reader kept the
# string. A kubeconfig is strings throughout apart from a few booleans, so the
# reader keeps every plain scalar as the text it was written as and resolves
# only true, false, and ~/null/empty as undef.
#
# The boolean fields of the kubeconfig schema (client-go's
# clientcmd/api/v1/types.go: preferences.colors, a cluster's
# insecure-skip-tls-verify and disable-compression, an exec block's
# provideClusterInfo) are read the way kubectl reads them: client-go turns the
# file into JSON with sigs.k8s.io/yaml on top of go-yaml v2, a YAML 1.1
# reader, so no/off/n/False are false there. The old reader kept them as
# strings, true in Perl - "insecure-skip-tls-verify: no" switched TLS
# verification off. Something that is no boolean at all fails, as it fails
# kubectl's decode.
#
# Also pinned, through the public Kubeconfig surface: the UTF-8 file read as
# characters, a byte order mark ignored, a file that is not UTF-8 refused
# without a warning; a multi-document file read as its first document, as
# client-go reads it, and a duplicate key as its last value; a broken file
# failing loud with a line number, without quoting the line (which can hold a
# token); an empty file skipped like a missing one.
use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Path::Tiny qw(path);
use Encode ();

use Kubernetes::REST::Kubeconfig;

my $tmpdir = tempdir(CLEANUP => 1);

# Written as UTF-8 bytes, the way every editor and kubectl writes them.
sub kubeconfig_file {
    my ($name, $yaml) = @_;
    my $file = path($tmpdir, $name);
    $file->spew_raw(Encode::encode('UTF-8', $yaml));
    return "$file";
}

sub kc { Kubernetes::REST::Kubeconfig->new(kubeconfig_path => $_[0]) }

# Run $code; return the error (undef if it lived) and the warnings it raised.
sub caught {
    my ($code) = @_;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $err = eval { $code->(); 1 } ? undef : "$@";
    return ($err, \@warnings);
}

my $TYPES = kubeconfig_file('types', <<'YAML');
apiVersion: v1
kind: Config
current-context: secure
clusters:
- name: skip
  cluster:
    server: https://skip.test:6443
    insecure-skip-tls-verify: true
- name: verify
  cluster:
    server: https://verify.test:6443
    insecure-skip-tls-verify: false
- name: default
  cluster:
    server: https://default.test:6443
contexts:
- name: secure
  context: { cluster: verify, user: tok }
- name: insecure
  context: { cluster: skip, user: tok }
- name: unset
  context: { cluster: default, user: tok }
- name: 1.0
  context: { cluster: verify, user: tok }
users:
- name: tok
  user:
    token: a-token
- name: plugin
  user:
    exec:
      apiVersion: client.authentication.k8s.io/v1
      command: get-token
      args:
      - 1.0
      - "1.0"
      - 0644
      - 012345678901
      - 0x1A
      - 0o14
      - 1e3
      - +1
      - .inf
      - 6443
      - "true"
      - yes
      - False
      - NULL
      env:
      - name: ACCOUNT
        value: 012345678901
      - name: EMPTY
        value:
      - name: TILDE
        value: ~
      - name: NULLED
        value: null
YAML

subtest 'insecure-skip-tls-verify keeps its true and false' => sub {
    my $kc = kc($TYPES);
    ok $kc->cluster('skip')->{'insecure-skip-tls-verify'}, 'true is true';
    ok defined $kc->cluster('verify')->{'insecure-skip-tls-verify'}
        && !$kc->cluster('verify')->{'insecure-skip-tls-verify'},
        'false is defined and false';

    # Where it matters: what the server object gets.
    is $kc->api('insecure')->server->ssl_verify_server, 0, 'true turns verification off';
    is $kc->api('secure')->server->ssl_verify_server, 1, 'false keeps it on';
    is $kc->api('unset')->server->ssl_verify_server, 1, 'absent keeps it on';
};

subtest 'every other plain scalar stays the text it was written as' => sub {
    my $exec = kc($TYPES)->user('plugin')->{exec};
    is_deeply $exec->{args}, [
        '1.0', '1.0', '0644', '012345678901', '0x1A', '0o14', '1e3', '+1',
        '.inf', '6443', 'true', 'yes', 'False', 'NULL',
    ], 'numbers, would-be booleans and would-be nulls are not rewritten';
    is $exec->{env}[0]{value}, '012345678901', 'an env value with a leading zero is kept';
    is $exec->{apiVersion}, 'client.authentication.k8s.io/v1', 'apiVersion untouched';
};

subtest '~, null and an empty value are undef' => sub {
    my $env = kc($TYPES)->user('plugin')->{exec}{env};
    ok !defined $env->[1]{value}, 'empty value';
    ok !defined $env->[2]{value}, '~';
    ok !defined $env->[3]{value}, 'null';
};

subtest 'a context named like a number is found by that name' => sub {
    my $kc = kc($TYPES);
    ok scalar(grep { $_ eq '1.0' } @{ $kc->contexts }), 'listed as "1.0", not "1"';
    is $kc->context('1.0')->{cluster}, 'verify', 'looked up as "1.0"';
};

subtest 'UTF-8 is read as characters, a byte order mark is ignored' => sub {
    # current-context first: behind an unstripped mark, its key would not be
    # "current-context".
    my $yaml = <<'YAML';
current-context: prod-münchen
apiVersion: v1
kind: Config
contexts:
- name: prod-münchen
  context: { cluster: c, user: u }
YAML
    my $plain = kubeconfig_file('utf8', $yaml);
    is kc($plain)->current_context_name, 'prod-münchen', 'decoded once, not twice';
    is length(kc($plain)->current_context_name), 12, 'ü is one character';

    my $bom = kubeconfig_file('bom', "\x{FEFF}$yaml");
    my ($err, $warnings) = caught(sub { kc($bom)->current_context_name });
    is $err, undef, 'a file with a byte order mark loads';
    is kc($bom)->current_context_name, 'prod-münchen',
        'and its first key is current-context, not the mark + current-context';
};

subtest 'a file that is not UTF-8 fails loud, without a warning' => sub {
    my $latin1 = path($tmpdir, 'latin1');
    $latin1->spew_raw("apiVersion: v1\ncurrent-context: m\xFCnchen\n");
    my ($err, $warnings) = caught(sub { kc("$latin1")->current_context_name });
    ok defined $err, 'dies';
    like $err, qr/UTF-8/, 'says what is wrong with it';
    is scalar(@$warnings), 0, 'no "does not map to Unicode" on the way'
        or diag explain $warnings;
};

# Until k88 this pinned the last document: that was what the libyaml reader
# returned in scalar context, not a decision. client-go's clientcmd.Load hands
# the whole file to sigs.k8s.io/yaml, whose go-yaml v2 Unmarshal "decodes the
# first document found"; the rest is never read. The client now does the same.
subtest 'multi-document file: the first document, as client-go reads it' => sub {
    my $file = kubeconfig_file('multi', <<'YAML');
current-context: first
---
current-context: last
YAML
    is kc($file)->current_context_name, 'first', 'the first document';
};

subtest 'a duplicate key: the last value, as before' => sub {
    my $file = kubeconfig_file('dup', <<'YAML');
current-context: first
current-context: last
YAML
    my ($err) = caught(sub { kc($file)->current_context_name });
    is $err, undef, 'not refused';
    is kc($file)->current_context_name, 'last', 'the later value wins';
};

# A kubeconfig with one cluster whose $field is the given YAML text.
sub bool_kubeconfig {
    my ($name, $field, $value) = @_;
    my %at = (
        'insecure-skip-tls-verify' => "clusters:\n- name: c\n  cluster:\n    server: https://c.test:6443\n    insecure-skip-tls-verify: $value\n",
        'disable-compression'      => "clusters:\n- name: c\n  cluster:\n    server: https://c.test:6443\n    disable-compression: $value\n",
        provideClusterInfo         => "clusters:\n- name: c\n  cluster:\n    server: https://c.test:6443\n",
        colors                     => "clusters:\n- name: c\n  cluster:\n    server: https://c.test:6443\npreferences:\n  colors: $value\n",
    );
    my $user = $field eq 'provideClusterInfo'
        ? "    exec:\n      command: get-token\n      provideClusterInfo: $value\n"
        : "    token: a-token\n";
    return kubeconfig_file($name, "apiVersion: v1\nkind: Config\ncurrent-context: ctx\n"
        . $at{$field}
        . "contexts:\n- name: ctx\n  context: { cluster: c, user: u }\n"
        . "users:\n- name: u\n  user:\n$user");
}

# go-yaml v2's resolve.go, the forms it resolves to a boolean. 1 and 0 go
# beyond it - kubectl refuses a number in a boolean field - and are accepted
# because the old reader took them and Perl writes booleans as 1 and 0.
my @TRUE  = (qw( y Y yes Yes YES true True TRUE on On ON 1 ));
my @FALSE = (qw( n N no No NO false False FALSE off Off OFF 0 ));

subtest 'insecure-skip-tls-verify: every YAML 1.1 false keeps TLS verification on' => sub {
    for my $value (@FALSE) {
        my $api = kc(bool_kubeconfig("false-$value", 'insecure-skip-tls-verify', $value))->api;
        ok $api->io->ssl_verify_server, "$value: the IO backend verifies";
        is $api->io->ua->ssl_opts('SSL_verify_mode'), 1, "$value: and hands SSL_verify_mode 1 to the agent";
    }
};

subtest 'insecure-skip-tls-verify: every YAML 1.1 true switches it off' => sub {
    for my $value (@TRUE) {
        my $api = kc(bool_kubeconfig("true-$value", 'insecure-skip-tls-verify', $value))->api;
        ok !$api->io->ssl_verify_server, "$value: the IO backend does not verify";
    }
};

subtest 'the other boolean fields are read the same way' => sub {
    my %get = (
        'disable-compression' => sub { $_[0]->cluster('c')->{'disable-compression'} },
        provideClusterInfo    => sub { $_[0]->user('u')->{exec}{provideClusterInfo} },
        # preferences has no accessor of its own.
        colors                => sub { $_[0]->_config->{preferences}{colors} },
    );
    for my $field (sort keys %get) {
        ok $get{$field}->(kc(bool_kubeconfig("$field-on", $field, 'on'))), "$field: on is true";
        my $off = $get{$field}->(kc(bool_kubeconfig("$field-off", $field, 'off')));
        ok defined $off && !$off, "$field: off is false";
    }
};

subtest 'a value that is no boolean fails, as it fails kubectl' => sub {
    for my $value ('maybe', '2', '[true]', '{ a: b }') {
        my $file = bool_kubeconfig("not-bool", 'insecure-skip-tls-verify', $value);
        my ($err, $warnings) = caught(sub { kc($file)->api });
        ok defined $err, "$value: dies";
        like $err, qr/insecure-skip-tls-verify of cluster 'c' is not a boolean: \Q$file\E/,
            "$value: names the field, the cluster and the file";
        is scalar(@$warnings), 0, "$value: without a warning" or diag explain $warnings;
    }
    my $file = bool_kubeconfig('not-bool-colors', 'colors', 'maybe');
    my ($err) = caught(sub { kc($file)->contexts });
    like $err, qr/preferences colors is not a boolean/, 'a field the client never uses fails the load too';
};

subtest 'null leaves a boolean field unset' => sub {
    my $kc = kc(bool_kubeconfig('null-bool', 'insecure-skip-tls-verify', '~'));
    ok !defined $kc->cluster('c')->{'insecure-skip-tls-verify'}, 'undef';
    ok $kc->api->io->ssl_verify_server, 'verification stays on';
};

subtest 'empty files are skipped like missing ones' => sub {
    my $real = kubeconfig_file('real', "current-context: real\n");
    for my $case (
        [ empty   => '' ],
        [ comment => "# nothing here\n" ],
        [ marker  => "---\n" ],
    ) {
        my ($name, $content) = @$case;
        my $file = kubeconfig_file($name, $content);
        is kc([ $file, $real ])->current_context_name, 'real', "$name file skipped in a merge";
    }
};

subtest 'broken YAML fails loud, with a line, without quoting it' => sub {
    my $token = 'sekrit-TOKEN-4f1c';
    my $file = kubeconfig_file('broken', <<"YAML");
apiVersion: v1
kind: Config
users:
- name: u
  user:
    token: $token: oops
YAML
    my ($err, $warnings) = caught(sub { kc($file)->current_context_name });
    ok defined $err, 'dies';
    like $err, qr/\bline\b\W*6\b/i, 'names the line';
    unlike $err, qr/\Q$token\E/, 'does not quote the token';
    unlike $err, qr/oops/, 'or anything else of that line';
    is scalar(@$warnings), 0, 'no warning on the way' or diag explain $warnings;

    my $tab = kubeconfig_file('tab', "apiVersion: v1\nusers:\n\t- name: $token\n");
    ($err) = caught(sub { kc($tab)->current_context_name });
    ok defined $err, 'a tab where indentation belongs dies too';
    unlike $err, qr/\Q$token\E/, 'without quoting the line';
};

done_testing;
