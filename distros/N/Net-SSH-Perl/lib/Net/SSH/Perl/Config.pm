package Net::SSH::Perl::Config;
use strict;
use warnings;

use Net::SSH::Perl::Constants qw( :protocol :kex );
use vars qw( %DIRECTIVES $AUTOLOAD );
use Carp qw( croak );

%DIRECTIVES = (
    BindAddress             => [ \&_set_str, 'bind_address' ],
    Host                    => [ \&_host ],
    BatchMode               => [ \&_batch_mode ],
    CertificateFile         => [ \&_certificate_file ],
    ChallengeResponseAuthentication => [ \&_set_yesno, 'auth_ch_res' ],
    CheckHostIP             => [ \&_set_yesno, 'check_host_ip' ],
    Cipher                  => [ \&_cipher ],
    Ciphers                 => [ \&_set_str, 'ciphers', KEX_DEFAULT_ENCRYPT, KEX_ALL_ENCRYPT ],
    Compression             => [ \&_set_yesno, 'compression' ],
    CompressionLevel        => [ \&_set_str, 'compression_level' ],
    ConnectTimeout          => [ \&_set_time, 'connect_timeout' ],
    DSAAuthentication       => [ \&_set_yesno, 'auth_dsa' ],
    FingerprintHash         => [ \&_set_str, 'fingerprint_hash' ],
    GlobalKnownHostsFile    => [ \&_set_str, 'global_known_hosts' ],
    HashKnownHosts          => [ \&_set_yesno, 'hash_known_hosts' ],
    HostKeyAlgorithms       => [ \&_set_host_keys, 'host_key_algorithms', KEX_DEFAULT_PK_ALG, KEX_ALL_PK_ALG ],
    HostName                => [ \&_set_str, 'hostname' ],
    IdentityFile            => [ \&_identity_file ],
    IdentitiesOnly          => [ \&_set_yesno, 'identities_only' ],
    KexAlgorithms           => [ \&_set_str, 'kex_algorithms', KEX_DEFAULT_KEX, KEX_ALL_KEX ],
    MACs                    => [ \&_set_str, 'macs', KEX_DEFAULT_MAC, KEX_ALL_MAC ],
    NumberOfPasswordPrompts => [ \&_set_str, 'number_of_password_prompts' ],
    PasswordAuthentication  => [ \&_set_yesno, 'auth_password' ],
    PasswordPromptHost      => [ \&_set_yesno, 'password_prompt_host' ],
    PasswordPromptLogin     => [ \&_set_yesno, 'password_prompt_login' ],
    Port                    => [ \&_set_str, 'port' ],
    Protocol                => [ \&_protocol ],
    ProxyCommand            => [ \&_proxy_command ],
    RhostsAuthentication    => [ \&_set_yesno, 'auth_rhosts' ],
    RhostsRSAAuthentication => [ \&_set_yesno, 'auth_rhosts_rsa' ],
    RSAAuthentication       => [ \&_set_yesno, 'auth_rsa' ],
    ServerAliveCountMax     => [ \&_set_str, 'server_alive_count_max' ],
    ServerAliveInterval     => [ \&_set_time, 'server_alive_interval' ],
    StrictHostKeyChecking   => [ \&_set_str, 'strict_host_key_checking' ],
    UpdateHostKeys          => [ \&_set_str, 'update_host_keys' ],
    UsePrivilegedPort       => [ \&_set_yesno, 'privileged' ],
    User                    => [ \&_set_str, 'user' ],
    UserKnownHostsFile      => [ \&_set_str, 'user_known_hosts' ],
);

# Either "Port 22" or "Port=22"
my $DIRECTIVE_LINE = qr/^\s*([^\s=]+)(?:\s*=\s*|\s+)(.+)$/;

sub new {
    my $class = shift;
    my $host  = shift;
    bless { host => $host, o => { @_ } }, $class;
}

sub get { $_[0]->{o}{ $_[1] } }

sub set {
    my($cfg, $key) = @_;
    $cfg->{o}{$key} = $_[2] if @_ == 3;
    $cfg->{o}{$key};
}

sub read_config {
    my($cfg, $conf_file) = @_;

    local $cfg->{_state} = { host => $cfg->{host}, host_matched => 1 };

    local($_, $/);
    $/ = "\n";
    open my $fh, '<', $conf_file or return;
    while (<$fh>) {
        next if !/\S/ || /^#/;
        my($key, $args) = $_ =~ $DIRECTIVE_LINE;
        next unless $key && defined $args && length $args;
        next unless $cfg->{_state}{host_matched} || $key eq "Host";

        my $code = $DIRECTIVES{$key}[0] or next;
        $cfg->{_state}{where} = "$conf_file line $.: ";
        $code->($cfg, $key, $args);
    }
    close $fh or warn qq{Could not close "$conf_file": $!\n};
}

sub merge_directive {
    my($cfg, $line) = @_;
    my($key, $args) = $line =~ $DIRECTIVE_LINE;
    return unless $key && defined $args && length $args;

    my $code = $DIRECTIVES{$key}[0] or return;
    $code->($cfg, $key, $args);
}

sub _host {
    my($cfg, $key, $host) = @_;
    (my $hostre = $host) =~ s/\*/.*/g;
    $hostre =~ s/\?/./g;
    if ($host eq '*' || $cfg->{_state}{host} =~ /^$hostre$/) {
        $cfg->{_state}{host_matched} = 1;
    }
    else {
        $cfg->{_state}{host_matched} = 0;
    }
}

sub _batch_mode {
    my($cfg, $key, $batch) = @_;
    return if exists $cfg->{o}{interactive};
    $cfg->{o}{interactive} = $batch eq "yes" ? 0 : 1;
}

sub _identity_file {
    my($cfg, $key, $id_file) = @_;
    $cfg->{identity_files} = []
        unless ref $cfg->{o}{identity_files} eq "ARRAY";
    $id_file =~ s!\A~!$ENV{HOME}!;
    push @{ $cfg->{o}{identity_files} }, $id_file;
}

sub _certificate_file {
    my($cfg, $key, $file) = @_;
    $file =~ s!\A~!$ENV{HOME}!;
    push @{ $cfg->{o}{certificate_files} }, $file;
}

# Not _set_str, since a command can start with a + or -
sub _proxy_command {
    my($cfg, $key, $command) = @_;
    return if exists $cfg->{o}{proxy_command};
    $command =~ s/\s+\z//s;
    $cfg->{o}{proxy_command} = $command;
    }

sub _protocol {
    my($cfg, $key, $p_list) = @_;
    return if exists $cfg->{o}{protocol};
    for my $p (split /\s*,\s*/, $p_list) {
        croak "Invalid protocol: must be 1 or 2"
            unless $p == 1 || $p == 2;
        $cfg->{o}{protocol} |= $p;
        if ($p == PROTOCOL_SSH1 && !($cfg->{o}{protocol} & PROTOCOL_SSH2)) {
            $cfg->{o}{protocol} |= PROTOCOL_SSH1_PREFERRED;
        }
    }
}

# Find what matches a list of names, which can have wildcards. These are
# in the same order as the names, with only one of each.
sub _matching {
    my($names, @list) = @_;
    $names =~ s/\s+\z//;
    my %seen;
    return grep { !$seen{$_}++ } map {
        ( my $pattern = quotemeta ) =~ s/\\([*?])/$1 eq '*' ? '.*' : '.'/ge;
        grep { /^$pattern\z/ } @list;
        } split /,/, $names;
    }

sub _set_str {
    my($cfg, $key, $value) = @_;
    return if exists $cfg->{o}{ $DIRECTIVES{$key}[1] };
    if ($value =~ s/^-//) {
        my $defaults = $DIRECTIVES{$key}[2] or return;
        my @defaults = split /,/, $defaults;
        my %remove = map { $_ => 1 } _matching($value, @defaults);
        $value = join ',', grep { !$remove{$_} } @defaults;
    }
    elsif ($value =~ s/^\+//) {
        my $all = $DIRECTIVES{$key}[3] or return;
        my @defaults = split /,/, $DIRECTIVES{$key}[2];
        my %default = map { $_ => 1 } @defaults;
        $value = join ',', @defaults,
            grep { !$default{$_} } _matching($value, split /,/, $all);
    }
    $cfg->{o}{ $DIRECTIVES{$key}[1] } = $value;
}

# These are all of the types that ssh knows. We don't support some of them,
# but they can be in the config files that we share with ssh.
{
    my @known = (
        map( { my $suffix = /^(?:sk|webauthn)-/ ? '@openssh.com' : '';
            ( "$_$suffix", "$_-cert-v01\@openssh.com" ) } qw(
            ssh-ed25519 rsa-sha2-512 rsa-sha2-256
            ecdsa-sha2-nistp521 ecdsa-sha2-nistp384 ecdsa-sha2-nistp256
            ssh-rsa ssh-dss
            sk-ssh-ed25519 sk-ecdsa-sha2-nistp256 sk-ecdsa-sha2-nistp384
            webauthn-sk-ecdsa-sha2-nistp256 webauthn-sk-ecdsa-sha2-nistp384
            ) ),
        map( { ( $_, "$_-cert" ) } qw( ssh-mldsa44-ed25519 ssh-mldsa87-p384 ) ),
        );

    sub _set_host_keys {
        my($cfg, $key, $value) = @_;
        $value =~ s/\s+\z//;
        my($sign, $types) = $value =~ /^([-+^]?)(.*)/;
        my @types;
        for my $type ( $sign eq '-' ? () : split /,/, $types ) {
            my @matches = _matching($type, @known)
                or croak $cfg->{_state}{where} || '', "Bad key types '$value'";
            push @types, @matches;
            }
        $value = join ',', @types unless $sign;
        _set_str($cfg, $key, $value);
        }
    }

{
    my %cipher_map = (
        idea     => 'IDEA',
        none     => 'None',
        des      => 'DES',
        '3des'   => 'DES3',
        arcfour  => 'RC4',
        blowfish => 'Blowfish',
    );

    sub _cipher {
        my($cfg, $key, $value) = @_;
        return if exists $cfg->{o}{cipher};
        $cfg->{o}{cipher} = $cipher_map{$value};
    }
}

sub _set_yesno {
    my($cfg, $key, $yesno) = @_;
    return if exists $cfg->{o}{ $DIRECTIVES{$key}[1] };
    if ($yesno eq "yes") {
        $cfg->{o}{ $DIRECTIVES{$key}[1] } = 1;
    }
    elsif ($yesno eq "no") {
        $cfg->{o}{ $DIRECTIVES{$key}[1] } = 0;
    }
    else {
        warn "Configuration setting for '$key' must be 'yes' or 'no'";
    }
}

# Seconds, or a time such as 1m30s
{
    my %seconds = ( '' => 1, s => 1, m => 60, h => 3600, d => 86_400, w => 604_800 );

    sub _set_time {
        my($cfg, $key, $value) = @_;
        return if exists $cfg->{o}{ $DIRECTIVES{$key}[1] };
        unless ($value =~ /^(?:none|(?:\d+[smhdw]?)+)\s*$/i) {
            warn "Configuration setting for '$key' must be a time, such as 30 or 1m30s\n";
            return;
            }
        my $total = 0;
        $total += $1 * $seconds{lc $2} while $value =~ /(\d+)([smhdw]?)/gi;
        $cfg->{o}{ $DIRECTIVES{$key}[1] } = $total;
        }
    }

sub AUTOLOAD {
    my $cfg = shift;
    (my $variable = $AUTOLOAD) =~ s/.*:://;
    return if $variable eq 'DESTROY';

    croak "No such configuration option $variable"
        unless exists $cfg->{o}{$variable};

    return @_ ? $cfg->set($variable, @_) : $cfg->get($variable);
}

1;
__END__

=head1 NAME

Net::SSH::Perl::Config - Load and manage SSH configuration

=head1 DEPRECATED

B<This module is part of Net::SSH::Perl, which is deprecated.> Use
L<Net::OpenSSH> instead.

=head1 SYNOPSIS

    use Net::SSH::Perl::Config;
    my $cfg = Net::SSH::Perl::Config->new($host, foo => 'bar');
    $cfg->read_config($config_file);
    my $v = $cfg->get('foo');

=head1 DESCRIPTION

I<Net::SSH::Perl::Config> manages configuration data for
I<Net::SSH::Perl>. It merges options handed to it at object
construction with options read from configuration files.
Just as in the actual ssh program, the first obtained value
of a configuration parameter is the value that's used; in
other words, values given in the original parameter list will
always override values read from configuration files.

The configuration files should be in the same format used
for the ssh command line program; see the I<ssh> manpage
for information on this format. I<Net::SSH::Perl::Config>
understands a subset of the configuration directives that
can live in these files; this subset matches up with the
functionality that I<Net::SSH::Perl> can support. Unknown
keywords will simply be skipped.

=head1 USAGE

=head2 Net::SSH::Perl::Config->new($host, %args)

Constructs a new configuration container object and returns
that object. I<$host> is the host to which you're applying
this configuration; you can leave it out (pass in an
undefined or empty argument) if it's not applicable to you.

I<$host> is needed for parsing the host-specific sections
of the configuration files; the I<Host> keyword restricts
a set of directives as applying to a particular host (or
set of hosts). When it encounters such a section,
I<Net::SSH::Perl::Config> will skip all of the directives
in the section unless the host matches I<$host>.

I<%args> can contain the same arguments that you can pass
to the I<new> method of I<Net::SSH::Perl>--those arguments
are eventually passed through to this method when setting
up the SSH object. The elements in I<%args> override values
in the configuration files.

=head2 $cfg->read_config($file)

Reads in the configuration file I<$file> and adds any
appropriate configuration data to the settings maintained
by the I<$cfg> object. If I<$file> is unreadable, simply
returns quietly.

As stated above, values read from the configuration files
are overridden by those passed in to the constructor.
Furthermore, if you're reading from several config files
in sequence, values read from the first files will override
those read from the second, third, fourth, etc. files.

=head2 $cfg->merge_directive($line)

Merges the directive option I<$line> into the configuration
settings in I<$cfg>. I<$line> should be an option in the format
used in the config file, eg. I<"BatchMode yes">. This is
useful for merging in directives that are not necessarily
in the config file, similar to how the B<-o> option works
in the I<ssh> command line program.

=head2 $cfg->get($key)

Returns the value of the configuration parameter I<$key>,
and undefined if that parameter has not been set.

=head2 $cfg->set($key, $value)

Sets the value of the parameter I<$key> to I<$value>, and
returns the new value.

=head1 AUTHOR & COPYRIGHTS

Please see the Net::SSH::Perl manpage for author, copyright,
and license information.

=cut
