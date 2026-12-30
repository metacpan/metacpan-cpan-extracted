package Kubernetes::REST::AuthExec;
our $VERSION = '1.115';
# ABSTRACT: Bearer token from an exec credential plugin, run again before it expires
use Moo;
use Carp qw(carp croak);
use File::Temp ();
use POSIX ();
use Time::Local qw(timegm);
use JSON::MaybeXS ();
use Kubernetes::REST::Kubeconfig::YAML;
use namespace::clean;


has command => (
    is => 'ro',
    required => 1,
);


has args => (
    is => 'ro',
    default => sub { [] },
);


has env => (
    is => 'ro',
    default => sub { [] },
);


has expiry_margin => (
    is => 'ro',
    default => sub { 60 },
);


has description => (
    is => 'ro',
    default => sub { 'exec credential' },
);


has _token => (
    is => 'rw',
    init_arg => undef,
);

has _expires => (
    is => 'rw',
    init_arg => undef,
);

# The plugin's output: an ExecCredential. Real plugins print it as JSON, but
# client-go decodes it with codecs.UniversalDecoder (plugin/pkg/client/auth/
# exec/exec.go), which tries the JSON serializer on JSON and falls back to
# the YAML one for anything else - so does this (k88). JSON is decoded from
# the bytes the plugin wrote, as UTF-8; YAML goes through the kubeconfig's
# reader, which keeps plain scalars as their text.
has _json => (
    is => 'lazy',
    init_arg => undef,
);

sub _build__json { JSON::MaybeXS->new(utf8 => 1) }

sub _yaml_class { 'Kubernetes::REST::Kubeconfig::YAML' }

sub BUILD {
    my ($self) = @_;
    # The first run is fatal: nothing to fall back on yet.
    $self->_refresh;
    return;
}

sub token {
    my ($self) = @_;


    my $expires = $self->_expires;
    if (defined $expires and $expires - time <= $self->expiry_margin) {
        eval { $self->_refresh; 1 }
            or carp 'Cannot renew the ' . $self->description . ': ' . $@;
    }
    return $self->_token;
}

sub _refresh {
    my ($self) = @_;
    my $cred = $self->_decode_credential($self->_run_plugin);
    my $status = ref $cred eq 'HASH' ? ($cred->{status} // {}) : {};

    my $token = $status->{token};
    unless (defined $token and length $token) {
        croak 'exec credential did not return a token: only token plugins are supported, not client certificate credentials'
            if $status->{clientCertificateData} or $status->{clientKeyData};
        croak 'exec credential did not return token';
    }

    $self->_token($token);
    $self->_expires($self->_parse_timestamp($status->{expirationTimestamp}));
    return $token;
}

# JSON first, then YAML, the order client-go's recognizing decoder takes.
# The JSON decoder's own message is not passed on: it quotes the output, and
# output that is not JSON may well be a bare token.
sub _decode_credential {
    my ($self, $output) = @_;
    # A read that finds nothing may give undef instead of '' (seen on Windows,
    # from the temporary file); either way the plugin printed nothing.
    $output //= '';
    my $cred;
    return $cred if eval { $cred = $self->_json->decode($output); 1 };
    my ($error, $doc) = $self->_yaml_class->first_document($output);
    croak 'exec credential output is neither JSON nor YAML: it '.$error if defined $error;
    return $doc;
}

# RFC3339: Z or +-hh:mm, optional fraction. Unparseable counts as no expiry.
sub _parse_timestamp {
    my ($self, $ts) = @_;
    return unless defined $ts;
    my ($y, $mo, $d, $h, $mi, $s, $zone) = "$ts" =~ /\A
        (\d{4})-(\d\d)-(\d\d) [Tt ] (\d\d):(\d\d):(\d\d) (?:\.\d+)?
        (Z|z|[+-]\d\d:?\d\d)
    \z/x or return;
    my $epoch = eval { timegm($s, $mi, $h, $d, $mo - 1, $y) };
    return unless defined $epoch;
    if ($zone =~ /\A([+-])(\d\d):?(\d\d)\z/) {
        my $offset = ($2 * 3600 + $3 * 60) * ($1 eq '-' ? -1 : 1);
        $epoch -= $offset;
    }
    return $epoch;
}

sub _run_plugin {
    my ($self) = @_;

    my $cmd = $self->command;
    my @args = @{$self->args};

    # Set up environment
    local %ENV = %ENV;
    for my $env (@{$self->env}) {
        $ENV{$env->{name}} = $env->{value};
    }

    # Win32 has no forking pipe open and runs a bare "-" through cmd.exe
    # instead (perlport, perlfork), so it takes the spawn branch below.
    return $self->_run_plugin_spawn($cmd, @args) if $^O eq 'MSWin32';

    # No shell: fork and exec with the indirect-object form, so even a bare
    # command (a one-element list, which perl would hand to /bin/sh when it
    # holds whitespace or metacharacters) is one program path and each arg is
    # exactly one argv element. stderr is inherited, so the plugin's own
    # complaint stays visible. A failed exec is reported through a pipe, as
    # perl does for the list form of open.
    pipe(my $err_r, my $err_w) or croak "exec credential pipe failed: $!";
    my $pid = open(my $fh, '-|');
    croak "exec credential command $cmd could not be started: $!"
        unless defined $pid;
    unless ($pid) {
        close $err_r;
        { CORE::exec {$cmd} $cmd, @args }
        my $errno = $! + 0;
        print {$err_w} $errno;
        close $err_w;
        POSIX::_exit(127);
    }
    close $err_w;
    my $exec_errno = do { local $/; <$err_r> };
    close $err_r;
    my $output = do { local $/; <$fh> };
    close $fh;
    my $status = $?;
    if (length $exec_errno) {
        local $! = $exec_errno;
        croak "exec credential command $cmd could not be started: $!";
    }
    croak "exec credential command $cmd was killed by signal " . ($status & 127)
        if $status & 127;
    croak "exec credential command $cmd exited with status " . ($status >> 8)
        if $status;

    return $output;
}

# One argument as the Microsoft C runtime (and perl.exe) reads it back: in
# double quotes, a double quote as \", backslashes in front of a double quote
# or of the closing quote doubled. An empty argument is "".
sub _quote_win32_arg {
    my ($self, $arg) = @_;
    $arg =~ s/(\\*)"/$1$1\\"/g;
    $arg =~ s/(\\+)\z/$1$1/;
    return qq{"$arg"};
}

# Where fork cannot be used (Windows): run the plugin with the indirect-object
# system, which never involves a shell either, with STDOUT pointed at a
# temporary file and read back afterwards. Same contract as the fork branch:
# one argv element per argument, stderr inherited, the failures worded alike.
sub _run_plugin_spawn {
    my ($self, $cmd, @args) = @_;

    my $tmp = File::Temp->new(TEMPLATE => 'k8s-exec-XXXXXXXX', TMPDIR => 1);
    binmode $tmp;

    STDOUT->flush;
    my $saved;
    my $had_stdout = open($saved, '>&', \*STDOUT);
    open(STDOUT, '>&', $tmp) or croak "exec credential could not redirect STDOUT: $!";

    # Windows: perl joins the arguments into one command line itself and puts
    # an argument holding a space in quotes without escaping a quote inside it,
    # but leaves one that already starts and ends with a quote alone. So every
    # argument is quoted here, by the rules of the C runtime that parses it.
    my @argv = $^O eq 'MSWin32' ? map { $self->_quote_win32_arg($_) } @args : @args;

    my ($rc, $errno, $status);
    if ($^O eq 'MSWin32') {
        # A failed spawn there sets status 255 (which a plugin can also exit
        # with) and raises the exec warning: made fatal, it is told apart.
        my $started = eval {
            use warnings FATAL => 'exec';
            $rc = CORE::system {$cmd} $cmd, @argv;
            ($errno, $status) = ($! + 0, $?);
            1;
        };
        ($errno, $rc) = ($! + 0, -1) unless $started;
    }
    else {
        # Not fatal: perl's fork child would catch it and carry on. The
        # parent gets -1 and $! for a failed start.
        no warnings 'exec';
        $rc = CORE::system {$cmd} $cmd, @argv;
        ($errno, $status) = ($! + 0, $?);
    }

    if ($had_stdout) { open(STDOUT, '>&', $saved) or croak "exec credential could not restore STDOUT: $!" }
    else             { close STDOUT }

    if ($rc == -1) {
        local $! = $errno;
        croak "exec credential command $cmd could not be started: $!";
    }
    croak "exec credential command $cmd was killed by signal " . ($status & 127)
        if $status & 127;
    croak "exec credential command $cmd exited with status " . ($status >> 8)
        if $status;

    seek $tmp, 0, 0 or croak "exec credential output could not be read: $!";
    return do { local $/; <$tmp> };
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::AuthExec - Bearer token from an exec credential plugin, run again before it expires

=head1 VERSION

version 1.115

=head1 SYNOPSIS

    use Kubernetes::REST::AuthExec;

    my $auth = Kubernetes::REST::AuthExec->new(
        command => 'aws',
        args    => [qw( eks get-token --cluster-name prod )],
    );

    my $api = Kubernetes::REST->new(
        server      => $server,
        credentials => $auth,
    );

=head1 DESCRIPTION

Authentication credentials from a kubeconfig C<exec> block (kubectl's
exec-credential-plugin mechanism, used for cloud IAM logins such as
C<aws eks get-token>). The plugin is run when the object is built, and its
output supplies C<status.token> and optionally C<status.expirationTimestamp>.
The output is read as JSON first, which is what real plugins emit, and only
when it is not JSON as YAML - the order C<client-go> takes. YAML is read by
L<Kubernetes::REST::Kubeconfig::YAML>, so a plain scalar in it stays the text
that was written.

The plugin is run again when the C<expirationTimestamp> lies within
L</expiry_margin> seconds of now (or already behind it). A plugin that reports
no C<expirationTimestamp> is never run a second time: the token is taken to be
valid for as long as the object lives.

The first run is fatal: the constructor dies if the plugin cannot be started,
is killed, exits non-zero, returns output that is neither JSON nor YAML, or
returns no token, because there is nothing to fall back on yet. The
neither-JSON-nor-YAML failure dies with C<exec credential output is neither
JSON nor YAML: it is not UTF-8> or C<... it is not valid YAML at line N, column
M>, and never quotes the output, which may be a bare token. A later run that fails only warns and the last good token stays in
use. Nothing runs the plugin again in reaction to a C<401> from the cluster; a
token the server rejects before its announced expiry stays in use until the
margin is reached.

Only token plugins are supported. A plugin that answers with
C<clientCertificateData>/C<clientKeyData> and no C<token> makes the constructor
die with C<exec credential did not return a token: only token plugins are
supported, not client certificate credentials>.

L<Kubernetes::REST> asks its C<credentials> for a C<token()> on every request,
so passing one of these is all a long-running process needs.

=head2 command

Required. The plugin program, run without a shell.

=head2 args

Array reference of arguments, each one argv element. Defaults to none.

=head2 env

Array reference of C<< { name => ..., value => ... } >> entries set in the
plugin's environment.

=head2 expiry_margin

Seconds before C<expirationTimestamp> at which the plugin is run again.
Defaults to 60. Has no effect for a plugin that reports no
C<expirationTimestamp>.

=head2 description

How this credential is named in error messages.

=head2 token

    my $token = $auth->token;

The bearer token. Runs the plugin again when its expirationTimestamp is within
C<expiry_margin> seconds; without an expirationTimestamp the token is never
renewed. A failed re-run warns and keeps the last good token.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST> - Main API client

=item * L<Kubernetes::REST::Kubeconfig> - Builds these from an C<exec> block

=item * L<Kubernetes::REST::AuthTokenFile> - The file-based counterpart

=item * L<Kubernetes::REST::Kubeconfig::YAML> - Reads the plugin's output when it is YAML

=back

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/kubernetes-rest/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2019-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
