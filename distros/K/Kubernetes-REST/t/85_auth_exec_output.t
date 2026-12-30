#!/usr/bin/env perl
# k88: what Kubernetes::REST::AuthExec accepts as a plugin's output. Real
# plugins print an ExecCredential as JSON, but client-go is not that strict:
# exec.go decodes stdout with codecs.UniversalDecoder, whose recognizer tries
# the JSON serializer on JSON and falls back to the YAML one for anything
# else. So: JSON first, then YAML - with the kubeconfig's reader, which keeps
# plain scalars as their text - and only output that is neither fails, with a
# message that does not quote what the plugin printed (it may be a token).
# Nothing the libyaml reader took before k88 is refused now.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

use Kubernetes::REST::AuthExec;

my $tmpdir = tempdir(CLEANUP => 1);
my $n = 0;

# A plugin that prints $output, byte for byte.
sub plugin {
    my ($output) = @_;
    my $script = path($tmpdir, 'plugin-'.++$n.'.pl');
    my $quoted = join ',', map { sprintf '"\\x%02x"', ord } split //, $output;
    $script->spew_raw('binmode STDOUT; print '.( length $output ? $quoted : "''" ).";\n");
    return "$script";
}

sub auth_for {
    my ($output) = @_;
    return Kubernetes::REST::AuthExec->new(command => $^X, args => [ plugin($output) ]);
}

sub caught {
    my ($code) = @_;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $err = eval { $code->(); 1 } ? undef : "$@";
    return ($err, \@warnings);
}

my $TOKEN = 'sekrit-TOKEN-9b2e';

subtest 'compact JSON' => sub {
    my $auth = auth_for(qq({"apiVersion":"client.authentication.k8s.io/v1","kind":"ExecCredential","status":{"token":"$TOKEN"}}\n));
    is $auth->token, $TOKEN, 'token read';
};

subtest 'JSON indented with tabs, as Go\'s MarshalIndent can print it' => sub {
    my $auth = auth_for(qq({\n\t"kind": "ExecCredential",\n\t"status": {\n\t\t"token": "$TOKEN",\n\t\t"expirationTimestamp": "2999-01-01T00:00:00Z"\n\t}\n}\n));
    is $auth->token, $TOKEN, 'token read';
};

subtest 'a token that looks like a number stays the token it is' => sub {
    is auth_for(qq({"status":{"token":"0123"}}))->token, '0123', 'leading zero kept';
};

subtest 'YAML output is read, as client-go reads it' => sub {
    my $auth = auth_for("kind: ExecCredential\nstatus:\n  token: $TOKEN\n");
    is $auth->token, $TOKEN, 'token read';
    is auth_for("status:\n  token: 0123\n")->token, '0123',
        'an unquoted token is kept as written, not read as a number';
    is auth_for("status:\n  token: first\n---\nstatus:\n  token: second\n")->token, 'first',
        'of several documents, the first';
};

subtest 'a bare token is no credential, as before' => sub {
    my ($err) = caught(sub { auth_for("$TOKEN\n") });
    like $err, qr/exec credential did not return token/, 'the message it had';
    unlike $err, qr/sekrit/, 'without quoting the output';
};

subtest 'output that is neither JSON nor YAML fails loud without quoting it' => sub {
    for my $case (
        [ 'truncated JSON'    => qq({"status":{"token":"$TOKEN"), qr/is not valid YAML/ ],
        [ 'a tab as indent'   => "status:\n\ttoken: $TOKEN\n",   qr/is not valid YAML at line 2/ ],
        [ 'bytes, not UTF-8'  => "status:\n  token: $TOKEN\xFF\n", qr/is not UTF-8/ ],
    ) {
        my ($what, $output, $reason) = @$case;
        my ($err, $warnings) = caught(sub { auth_for($output) });
        ok defined $err, "$what: dies";
        like $err, qr/exec credential output is neither JSON nor YAML/, "$what: says what it expected";
        like $err, $reason, "$what: and what is wrong with it";
        unlike $err, qr/sekrit/, "$what: does not quote the output";
        is scalar(@$warnings), 0, "$what: no warning" or diag explain $warnings;
    }
};

subtest 'no output at all' => sub {
    my ($err) = caught(sub { auth_for('') });
    ok defined $err, 'dies';
    like $err, qr/did not return token/, 'the message it had';
};

subtest 'a run that reads back undef is no output either' => sub {
    # Windows reads the plugin's stdout back from a temporary file, and there
    # an empty one came back as undef, which was refused as 'not UTF-8'.
    {
        package SilentUndefAuth;
        use Moo;
        extends 'Kubernetes::REST::AuthExec';
        sub _run_plugin { undef }
    }
    my ($err, $warnings) = caught(sub { SilentUndefAuth->new(command => $^X) });
    like $err, qr/exec credential did not return token/, 'the message of no output';
    is scalar(@$warnings), 0, 'no warning' or diag explain $warnings;
};

subtest 'JSON without a token keeps its message' => sub {
    my ($err) = caught(sub { auth_for(qq({"kind":"ExecCredential","status":{}})) });
    like $err, qr/exec credential did not return token/, 'unchanged';
};

done_testing;
