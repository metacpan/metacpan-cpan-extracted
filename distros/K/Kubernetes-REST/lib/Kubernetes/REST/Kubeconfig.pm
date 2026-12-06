package Kubernetes::REST::Kubeconfig;
# ABSTRACT: Parse kubeconfig files and create Kubernetes::REST instances
our $VERSION = '1.114';
use Moo;
use Carp qw(croak);
use Config ();
use Path::Tiny qw(path);
use MIME::Base64 qw(decode_base64);
use Kubernetes::REST;
use Kubernetes::REST::Server;
use Kubernetes::REST::AuthToken;
use Kubernetes::REST::AuthTokenFile;
use Kubernetes::REST::AuthExec;
use Kubernetes::REST::Kubeconfig::YAML;
use namespace::clean;


has kubeconfig_path => (
    is => 'ro',
    default => sub { $_[0]->_default_kubeconfig_path },
);


sub _default_kubeconfig_path {
    my $self = shift;
    if (defined $ENV{KUBECONFIG} and length $ENV{KUBECONFIG}) {
        $self->_set_kubeconfig_path_from_env(1);
        return $ENV{KUBECONFIG};
    }
    return undef unless defined $ENV{HOME} and length $ENV{HOME};
    return "$ENV{HOME}/.kube/config";
}

# Whether kubeconfig_path is the KUBECONFIG environment variable, for the one
# message that has to say where a value came from. Only the default knows: once
# constructed, an explicit kubeconfig_path => $ENV{KUBECONFIG} looks the same.
has _kubeconfig_path_from_env => (
    is => 'ro',
    init_arg => undef,
    writer => '_set_kubeconfig_path_from_env',
);

my $PATH_SEP = $Config::Config{path_sep} || ':';

# The kubeconfig content where its file name belongs - kubeconfig_path => $yaml,
# KUBECONFIG="$(cat config)". No file name a caller means holds a line break or
# a NUL, and none opens like a JSON or YAML document. Stat-ing such a value
# warns, and naming it in "Kubeconfig not found" put every token and key of the
# kubeconfig into the logs.
sub _is_document {
    my ($self, $value) = @_;
    return $value =~ /[\n\r\0]/ || $value =~ /\A\s*(?:[{\[]|---)/;
}

has kubeconfig_paths => (
    is => 'lazy',
    init_arg => undef,
    builder => sub {
        my $self = shift;
        my $path = $self->kubeconfig_path;
        return [] unless defined $path;
        my @entries = ref $path eq 'ARRAY' ? @$path : split /\Q$PATH_SEP\E/, $path, -1;
        # Per entry, so a document appended to a list ("path:{...}") is caught
        # too. The split leaves line breaks and NULs where they were, so for
        # those this is the same as looking at the whole value.
        if (grep { defined and $self->_is_document($_) } @entries) {
            # Reached through lazy builders (api -> _config -> here): trusting
            # Moo's generated accessors for this croak names the caller's line,
            # not one in this file. Names the option or the variable, never the
            # value: the value is the secret.
            local our @CARP_NOT = ('Method::Generate::Accessor::_Generated');
            croak 'kubeconfig expects a path, got a document in '
                . ($self->_kubeconfig_path_from_env
                    ? 'the environment variable KUBECONFIG' : 'kubeconfig_path')
                . ' - pass the name of a kubeconfig file, not its content';
        }
        return [ grep { defined and length } @entries ];
    },
);


has context_name => (
    is => 'ro',
    predicate => 1,
);


has refresh_token_files => (
    is => 'ro',
    default => sub { 1 },
);


has _config => (
    is => 'lazy',
    builder => sub {
        my $self = shift;
        my @configs;
        for my $path (@{ $self->kubeconfig_paths }) {
            # A file the list names but that is not there is not an error, the
            # same way it is not one for kubectl.
            next unless -f $path;
            my $config = $self->_load_file($path);
            next unless ref $config eq 'HASH';
            # While the file is being read is the only place where its own
            # directory is still known: the merge below keeps whole entries but
            # not where they came from, and with several files merged that
            # directory differs per entry.
            push @configs, $self->_resolve_file_references($config, $path);
        }
        return undef unless @configs;
        return $self->_merge_configs(@configs);
    },
);

# Reads a kubeconfig file's YAML (k88); the same reader takes an exec
# plugin's YAML output in Kubernetes::REST::AuthExec.
sub _yaml_class { 'Kubernetes::REST::Kubeconfig::YAML' }

# One kubeconfig file as its data: read as UTF-8, a byte order mark dropped,
# the first document of several, as client-go reads it, and the boolean
# fields read as kubectl reads them. A file that is not UTF-8, not YAML or
# holds something else than a boolean in a boolean field dies naming the
# file and, for YAML, the line and column - never the text there, which can
# be a token or a key.
sub _load_file {
    my ($self, $path) = @_;
    # Reached through the lazy _config: trusting Moo's generated accessors
    # names the caller's line, not one in this file.
    local our @CARP_NOT = ('Method::Generate::Accessor::_Generated');

    my ($error, $config) = $self->_yaml_class->first_document(path($path)->slurp_raw);
    croak 'kubeconfig '.$error.': '.$path if defined $error;
    return $config unless ref $config eq 'HASH';
    return $self->_normalize_booleans($config, $path);
}

# What a boolean field of the kubeconfig may hold, and what it means. client-go
# turns the file into JSON with sigs.k8s.io/yaml, which parses with go-yaml v2,
# a YAML 1.1 reader: these are the forms its resolve.go makes a boolean. The
# reader here keeps them as text, so "insecure-skip-tls-verify: no" was the
# string "no", true in Perl, and switched TLS verification off (k88). 1 and 0
# go beyond go-yaml - kubectl refuses a number in a boolean field - and stay
# accepted because the reader before k88 took them and Perl writes booleans
# that way. '' is a plain false as the reader returns it.
my %BOOLEAN = (
    (map { $_ => 1 } qw(y Y yes Yes YES true True TRUE on On ON 1)),
    (map { $_ => 0 } qw(n N no No NO false False FALSE off Off OFF 0), ''),
);

# The boolean fields of the kubeconfig schema, as client-go's
# tools/clientcmd/api/v1/types.go declares them, set to a Perl true or false.
# Only these: made schema-wide, every string "no" or "on" (an exec arg, a
# name) would turn into a boolean. null leaves a field unset. Anything else -
# "maybe", 2, a list - fails the load, as it fails kubectl's decode into a
# Go bool, rather than counting as true.
sub _normalize_booleans {
    my ($self, $config, $path) = @_;

    my @fields;
    push @fields, [ $config->{preferences}, 'colors', 'preferences colors' ]
        if ref $config->{preferences} eq 'HASH';
    for my $entry (ref $config->{clusters} eq 'ARRAY' ? @{ $config->{clusters} } : ()) {
        next unless ref $entry eq 'HASH' and ref $entry->{cluster} eq 'HASH';
        my $name = $entry->{name} // '';
        push @fields, map { [ $entry->{cluster}, $_, $_." of cluster '".$name."'" ] }
            qw(insecure-skip-tls-verify disable-compression);
    }
    for my $entry (ref $config->{users} eq 'ARRAY' ? @{ $config->{users} } : ()) {
        next unless ref $entry eq 'HASH' and ref $entry->{user} eq 'HASH'
            and ref $entry->{user}{exec} eq 'HASH';
        my $name = $entry->{name} // '';
        push @fields, [ $entry->{user}{exec}, 'provideClusterInfo', "provideClusterInfo of user '".$name."'" ];
    }

    for my $field (@fields) {
        my ($hash, $key, $what) = @$field;
        next unless defined $hash->{$key};
        my $bool = ref $hash->{$key} ? undef : $BOOLEAN{ $hash->{$key} };
        croak 'kubeconfig field '.$what.' is not a boolean: '.$path unless defined $bool;
        $hash->{$key} = $bool ? !!1 : !!0;
    }
    return $config;
}

# The file references a kubeconfig entry can hold, per section: the key of the
# entry body, and the fields in it that name a file. The *-data twins hold
# base64 content rather than a path and are none of this code's business, and
# neither is an exec plugin's command, which is looked up in PATH.
my %FILE_REFERENCES = (
    clusters => { body => 'cluster', fields => ['certificate-authority'] },
    users    => { body => 'user',    fields => [qw(client-certificate client-key tokenFile)] },
);

sub _resolve_file_references {
    my ($self, $config, $file) = @_;

    # Absolute, so the result survives a later chdir - the file itself may well
    # have been named relatively.
    my $dir = path($file)->absolute->parent;

    for my $section (sort keys %FILE_REFERENCES) {
        my $spec = $FILE_REFERENCES{$section};
        for my $entry (@{ $config->{$section} // [] }) {
            next unless ref $entry eq 'HASH';
            my $body = $entry->{ $spec->{body} };
            next unless ref $body eq 'HASH';
            for my $field (@{ $spec->{fields} }) {
                my $value = $body->{$field};
                next unless defined $value and !ref $value and length $value;
                next if path($value)->is_absolute;
                $body->{$field} = $dir->child($value)->stringify;
            }
        }
    }

    return $config;
}

# The sections keyed by name, which are unioned; everything else is a plain
# top-level key taken from the first file that has it.
my @NAMED_SECTIONS = qw(clusters contexts users);
my %IS_NAMED_SECTION = map { $_ => 1 } @NAMED_SECTIONS;

sub _merge_configs {
    my ($self, @configs) = @_;

    my (%merged, %seen);
    for my $config (@configs) {
        for my $section (@NAMED_SECTIONS) {
            for my $entry (@{ $config->{$section} // [] }) {
                next unless ref $entry eq 'HASH' and defined $entry->{name};
                next if $seen{$section}{ $entry->{name} }++;
                push @{ $merged{$section} }, $entry;
            }
        }
        for my $key (grep { !$IS_NAMED_SECTION{$_} } keys %$config) {
            next if exists $merged{$key};
            my $value = $config->{$key};
            next unless defined $value;
            next if !ref $value and !length $value;
            $merged{$key} = $value;
        }
    }

    return \%merged;
}

sub _kubeconfig_paths_string {
    my $self = shift;
    my $paths = $self->kubeconfig_paths;
    return join($PATH_SEP, @$paths) if @$paths;
    return 'neither KUBECONFIG nor HOME is set';
}

sub _not_found_error {
    my $self = shift;
    return 'Kubeconfig not found: ' . $self->_kubeconfig_paths_string;
}

# The two ways a lookup fails before a single name is compared: the kubeconfig
# defines no such section at all, or there is no name to look for. Both used to
# reach _find_by_name, which compared against undef and croaked "not found: "
# with nothing behind the colon - an unusable kubeconfig, described in a way
# nobody can act on.
sub _assert_lookup {
    my ($self, $config, $section, $name, $missing_name_error) = @_;
    my $entries = $config->{$section};
    croak "kubeconfig defines no $section: " . $self->_kubeconfig_paths_string
        unless ref $entries eq 'ARRAY' and @$entries;
    croak "$missing_name_error: " . $self->_kubeconfig_paths_string
        unless defined $name and length $name;
    return;
}

sub current_context_name {
    my $self = shift;


    return $self->context_name if $self->has_context_name;
    my $config = $self->_config
        or croak $self->_not_found_error;
    return $config->{'current-context'};
}

sub contexts {
    my $self = shift;


    my $config = $self->_config
        or croak $self->_not_found_error;
    return [ map { $_->{name} } @{$config->{contexts} // []} ];
}

sub _find_by_name {
    my ($self, $list, $name) = @_;
    for my $item (@{$list // []}) {
        return $item if $item->{name} eq $name;
    }
    return undef;
}

sub context {
    my ($self, $name) = @_;


    my $config = $self->_config
        or croak $self->_not_found_error;
    $name //= $self->current_context_name;
    $self->_assert_lookup($config, 'contexts', $name,
        'kubeconfig has no current-context set');
    my $ctx = $self->_find_by_name($config->{contexts}, $name)
        or croak "Context not found: $name";
    return $ctx->{context};
}

sub cluster {
    my ($self, $name) = @_;


    my $config = $self->_config
        or croak $self->_not_found_error;
    $self->_assert_lookup($config, 'clusters', $name, 'no cluster name given');
    my $cluster = $self->_find_by_name($config->{clusters}, $name)
        or croak "Cluster not found: $name";
    return $cluster->{cluster};
}

sub user {
    my ($self, $name) = @_;


    my $config = $self->_config
        or croak $self->_not_found_error;
    $self->_assert_lookup($config, 'users', $name, 'no user name given');
    my $user = $self->_find_by_name($config->{users}, $name)
        or croak "User not found: $name";
    return $user->{user};
}

sub _resolve_cert {
    my ($self, $hash, $key) = @_;

    my $data_key = "${key}-data";
    if (my $data = $hash->{$data_key}) {
        return (pem => decode_base64($data));
    }

    if (my $file = $hash->{$key}) {
        return (file => $file);
    }

    return ();
}

sub api {
    my ($self, $context_name, @options) = @_;


    # Checked before the kubeconfig is read: a mistake in the call, not in the
    # kubeconfig. The message names the key, never the value.
    croak 'api() takes a context name and then key/value options,'
        . ' got an odd number of option elements'
        if @options % 2;
    my %options = @options;
    for my $key (qw(server credentials)) {
        croak "api() builds $key from the kubeconfig, $key is not an option"
            if exists $options{$key};
    }

    # If no kubeconfig, try in-cluster
    unless ($self->_config) {
        return $self->_in_cluster_api(%options)
            // croak $self->_not_found_error . " and not running in-cluster";
    }

    $context_name //= $self->current_context_name;
    my $ctx = $self->context($context_name);
    my $cluster = $self->cluster($ctx->{cluster});
    my $user = $self->user($ctx->{user});

    # Build server config
    my %server = (
        endpoint => $cluster->{server},
    );

    if (my %ca = $self->_resolve_cert($cluster, 'certificate-authority')) {
        $server{ $ca{pem} ? 'ssl_ca_pem' : 'ssl_ca_file' } = $ca{pem} // $ca{file};
    }

    if ($cluster->{'insecure-skip-tls-verify'}) {
        $server{ssl_verify_server} = 0;
    } else {
        $server{ssl_verify_server} = 1;
    }

    if (my %cert = $self->_resolve_cert($user, 'client-certificate')) {
        $server{ $cert{pem} ? 'ssl_cert_pem' : 'ssl_cert_file' } = $cert{pem} // $cert{file};
    }

    if (my %key = $self->_resolve_cert($user, 'client-key')) {
        $server{ $key{pem} ? 'ssl_key_pem' : 'ssl_key_file' } = $key{pem} // $key{file};
    }

    # Build credentials
    my $credentials;
    if (my $token = $user->{token}) {
        $credentials = Kubernetes::REST::AuthToken->new(token => $token);
    } elsif (my $token_file = $user->{tokenFile}) {
        $credentials = $self->_token_file_credential(
            $token_file, "tokenFile of user '$ctx->{user}'"
        );
    } elsif (my $exec = $user->{exec}) {
        $credentials = $self->_exec_credential($exec);
    } else {
        # No token auth, might be using client certs only
        $credentials = Kubernetes::REST::AuthToken->new(token => '');
    }

    return Kubernetes::REST->new(
        %options,
        server => Kubernetes::REST::Server->new(%server),
        credentials => $credentials,
    );
}

# Credentials for a file holding a bearer token: a user's tokenFile, or the
# service account token mounted into a pod. Both are written by something else
# - the kubelet, a login helper - and both are rotated under a running process,
# so both get credentials that notice.
sub _token_file_credential {
    my ($self, $file, $what) = @_;

    return Kubernetes::REST::AuthTokenFile->new(
        file => $file,
        description => $what,
        refresh => $self->refresh_token_files ? 1 : 0,
    );
}

sub _exec_credential {
    my ($self, $exec) = @_;

    return Kubernetes::REST::AuthExec->new(
        command => $exec->{command},
        args => $exec->{args} // [],
        env => $exec->{env} // [],
    );
}

our $SA_TOKEN = '/var/run/secrets/kubernetes.io/serviceaccount/token';
our $SA_CA    = '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt';

sub _in_cluster_api {
    my ($self, %options) = @_;
    return undef unless -f $SA_TOKEN;

    my $host = $ENV{KUBERNETES_SERVICE_HOST} // 'kubernetes.default.svc';
    my $port = $ENV{KUBERNETES_SERVICE_PORT} // '443';
    $host = "[$host]" if $host =~ /:/ && $host !~ /^\[/;

    return Kubernetes::REST->new(
        %options,
        server => Kubernetes::REST::Server->new(
            endpoint          => "https://$host:$port",
            ssl_ca_file       => $SA_CA,
            ssl_verify_server => 1,
        ),
        credentials => $self->_token_file_credential(
            $SA_TOKEN, 'service account token'
        ),
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::Kubeconfig - Parse kubeconfig files and create Kubernetes::REST instances

=head1 VERSION

version 1.114

=head1 SYNOPSIS

    use Kubernetes::REST::Kubeconfig;

    # Use default kubeconfig and current context
    my $kc = Kubernetes::REST::Kubeconfig->new;
    my $api = $kc->api;

    # Specify kubeconfig and context
    my $kc = Kubernetes::REST::Kubeconfig->new(
        kubeconfig_path => '/path/to/kubeconfig',
        context_name => 'my-cluster',
    );

    # Several kubeconfigs, merged the way kubectl merges $KUBECONFIG
    my $kc = Kubernetes::REST::Kubeconfig->new(
        kubeconfig_path => '/etc/kube/base:/home/me/.kube/extra',
    );
    my $kc = Kubernetes::REST::Kubeconfig->new(
        kubeconfig_path => [ '/etc/kube/base', '/home/me/.kube/extra' ],
    );

    # List available contexts
    my $contexts = $kc->contexts;

    # Get API for specific context
    my $api = $kc->api('production');

    # Without asking the cluster for its resource map
    my $api = $kc->api(undef, resource_map_from_cluster => 0);

    # Inside a Kubernetes pod: no kubeconfig needed, auto-detects service account
    my $api = Kubernetes::REST::Kubeconfig->new->api;

=head1 DESCRIPTION

Parses Kubernetes kubeconfig files (typically C<~/.kube/config>) and creates configured L<Kubernetes::REST> instances.

Several kubeconfig files can be given at once - as the C<:>-separated list
C<kubectl> expects in C<KUBECONFIG>, or as an arrayref - and are merged into
one configuration the way C<kubectl> merges them. See L</MERGING>.

When no kubeconfig file is found, automatically falls back to in-cluster
authentication using the pod's service account token.

Supports:

=over 4

=item * Multiple clusters and contexts

=item * Merging several kubeconfig files, C<kubectl>-style

=item * Token authentication, inline or from a C<tokenFile>

=item * Client certificate authentication

=item * Inline certificate data (base64 encoded)

=item * External certificate files

=item * Exec-based credential plugins

=item * In-cluster service account auto-detection

=back

=head2 kubeconfig_path

Path to the kubeconfig file: a single path, a C<$Config{path_sep}>-separated
list of paths (C<:> on Unix, C<;> on Win32), or an arrayref of paths. A list is
merged as described in L</MERGING>; a single path behaves exactly as it always
has.

Defaults to the C<KUBECONFIG> environment variable if it is set and not empty,
otherwise to C<~/.kube/config>. With neither C<KUBECONFIG> nor C<HOME> set
there is no path to guess, and the default is C<undef>: L</api> then goes
straight to in-cluster authentication, and every method that needs a file
croaks naming the two missing variables instead of reaching for C</.kube/config>.

The split list, without empty entries, is L</kubeconfig_paths>.

It takes the name of a file, never the kubeconfig's content. A value that looks
like content - one with a line break or a NUL byte in it, or one that starts
with C<{>, C<[> or C<--->, as a list entry too - is a mistake and dies with
C<kubeconfig expects a path, got a document in kubeconfig_path - pass the name of a kubeconfig file, not its content>
(C<in the environment variable KUBECONFIG> when the default came from there),
at the first method that needs the kubeconfig. The message does not quote the
value, which holds tokens and keys, and L</api> does not fall back to in-cluster
authentication: this is not a kubeconfig that is missing. A kubeconfig held in
memory has to be written to a file first.

=head2 kubeconfig_paths

Arrayref of the individual kubeconfig paths L</kubeconfig_path> names, in the
order they are merged, with empty entries removed. Derived from
C<kubeconfig_path> and not settable on its own. Empty when neither
C<KUBECONFIG> nor C<HOME> is set.

The paths are not checked for existence here - see L</MERGING> for what happens
to entries that are not there. A document where a path belongs dies here, see
L</kubeconfig_path>.

=head2 context_name

Optional. The context name to use. If not specified, uses the current-context from the kubeconfig.

=head2 refresh_token_files

Whether a token that comes from a file - a user's C<tokenFile>, or the service
account token of the in-cluster fallback - is re-read when the file changes.
True by default; see L</TOKEN FILES AND ROTATION>.

Set it to false and such a token is read once, when L</api> builds the client,
and never again, which is what this module did before it could refresh.

    my $kc = Kubernetes::REST::Kubeconfig->new(refresh_token_files => 0);

It reaches every client this object builds. A caller who wants it per client
can build a second C<Kubernetes::REST::Kubeconfig> - they are cheap, and the
kubeconfig is only read when a client is actually built.

=head2 current_context_name

    my $name = $kc->current_context_name;

Returns the current context name (either from C<context_name> attribute or from the kubeconfig's C<current-context>). With several kubeconfig files merged, C<current-context> is the one from the first file that sets it.

=head2 contexts

    my $contexts = $kc->contexts;

Returns an arrayref of all available context names from the kubeconfig, or from every merged kubeconfig.

=head2 context

    my $ctx = $kc->context;
    my $ctx = $kc->context('production');

Look up a context entry by name and return its C<context> hashref (with C<cluster>, C<user>, and optional C<namespace> keys). Defaults to C<current_context_name> when C<$name> is omitted. Croaks if the context is not found, and, before it gets that far, with a message naming the kubeconfig if the kubeconfig defines no contexts at all or has no C<current-context> to fall back to.

=head2 cluster

    my $cluster = $kc->cluster('prod-cluster');

Look up a cluster entry by name and return its C<cluster> hashref (with keys such as C<server>, C<certificate-authority>/C<certificate-authority-data>, and C<insecure-skip-tls-verify>). The two boolean fields C<insecure-skip-tls-verify> and C<disable-compression> come back as Perl booleans, read the way C<kubectl> reads them, see L</HOW THE FILE IS READ>. Croaks if the cluster is not found, and, before it gets that far, with a message naming the kubeconfig if the kubeconfig defines no clusters at all or no name was given.

=head2 user

    my $user = $kc->user('token-user');

Look up a user entry by name and return its C<user> hashref (with keys such as C<token>, C<client-certificate>/C<client-certificate-data>, C<client-key>/C<client-key-data>, or C<exec>). Croaks if the user is not found, and, before it gets that far, with a message naming the kubeconfig if the kubeconfig defines no users at all or no name was given.

=head2 api

    my $api = $kc->api;
    my $api = $kc->api('production');
    my $api = $kc->api(undef, resource_map_from_cluster => 0);
    my $api = $kc->api('production', resource_map_from_cluster => 0);

Create a L<Kubernetes::REST> instance (with a L<Kubernetes::REST::Server> built from the cluster entry and credentials built from the user entry) configured from the kubeconfig. If C<$context_name> is provided, uses that context; otherwise uses the current context.

Anything after the context name is a list of options and is passed on, as given, to C<< Kubernetes::REST->new >> next to the C<server> and C<credentials> built here - on the in-cluster fallback as well. They are not checked here; any attribute of L<Kubernetes::REST> will do. Use C<undef> as the context name to keep the current context. C<server> and C<credentials> are not options and croak with C<api() builds server from the kubeconfig, server is not an option> (likewise for C<credentials>), as does an odd-length option list with C<api() takes a context name and then key/value options, got an odd number of option elements>, in both cases before the kubeconfig is read.

The usual use is C<< resource_map_from_cluster => 0 >>: the client then never reads C</api> and C</apis>, so a discovery that fails adds nothing to STDERR, and the built-in L<IO::K8s> resource map is used. See L<Kubernetes::REST/resource_map_from_cluster>.

Certificate and key material can come from either an inline base64 C<*-data> field or a plain file-path field in the kubeconfig. Inline data is decoded and passed to L<Kubernetes::REST::Server> as an in-memory PEM string (C<ssl_ca_pem>/C<ssl_cert_pem>/C<ssl_key_pem>). This module writes no temporary file for it, so the returned L<Kubernetes::REST> instance keeps working after this C<Kubernetes::REST::Kubeconfig> object is garbage-collected. (What the IO backend does with an inline CA is its own business: L<Kubernetes::REST::LWPIO/ssl_ca_pem> and L<Kubernetes::REST::HTTPTinyIO/ssl_ca_pem> keep a private temporary file for it, owned by the backend object and not by this one.) A file path is passed on as C<ssl_ca_file>/C<ssl_cert_file>/C<ssl_key_file>, absolute: a relative one is resolved against the directory of the kubeconfig that defined the entry, see L</MERGING>.

User authentication is resolved in this order: a plain C<token> field; a C<tokenFile>, whose content is the bearer token; an C<exec> block (kubectl's exec-credential-plugin mechanism, used for e.g. cloud IAM auth), which runs the configured C<command> (with C<args> and any C<env> entries applied to the child process) and reads C<status.token> from its output (read as JSON first and, when that is not JSON, as YAML, the order C<client-go> takes; see L<Kubernetes::REST::AuthExec>); otherwise an empty token, for setups that authenticate via client certificate alone.

An C<exec> block is handed to L<Kubernetes::REST> as a L<Kubernetes::REST::AuthExec>. The plugin runs when C<api()> builds the client, and again when the C<status.expirationTimestamp> it reported is within 60 seconds; a plugin that reports none is never run a second time. The first run is fatal. A later run that fails only warns and keeps the last good token, and a C<401> does not trigger a new run. Only token plugins are supported: one that answers with C<clientCertificateData>/C<clientKeyData> instead of a token makes C<api()> die with C<only token plugins are supported, not client certificate credentials>. L</refresh_token_files> does not apply to an C<exec> block.

That order is C<kubectl>'s. An inline C<token> wins over a C<tokenFile> - client-go's C<getUserIdentificationPartialConfig> reads the file only when there is no inline token - and either of them wins over an C<exec> block, which C<kubectl> skips whenever a request already carries an C<Authorization> header. An C<exec> plugin is therefore not run at all when the user also has a token or a token file.

A C<tokenFile> that cannot be read, or that holds nothing but whitespace, is a fatal error naming the user and the file. It is deliberately not a fall-through to the next mechanism: a kubeconfig saying where its token lives is a statement about how this user authenticates, and quietly carrying on would produce a 401 from the cluster with nothing pointing at the file. Leading and trailing whitespace is stripped - such files almost always end in a newline, and a newline in an C<Authorization> header does not reach the server as intended.

A C<tokenFile> is handed to L<Kubernetes::REST> as a L<Kubernetes::REST::AuthTokenFile>, which reads the file again when it changes, so a rotated token is picked up without rebuilding the client. The in-cluster service account token works the same way. See L</TOKEN FILES AND ROTATION>, and L</refresh_token_files> to turn it off.

Falls back to in-cluster service account authentication when no kubeconfig
file is found - none of the merged paths exists, or there is no path at all
because neither C<KUBECONFIG> nor C<HOME> is set - and the pod has a mounted
token at
C</var/run/secrets/kubernetes.io/serviceaccount/token>. In that case the API
server address comes from the C<KUBERNETES_SERVICE_HOST>/C<KUBERNETES_SERVICE_PORT>
environment variables (defaulting to C<kubernetes.default.svc:443>), and the
cluster CA is read from C</var/run/secrets/kubernetes.io/serviceaccount/ca.crt>.

A kubeconfig's content in C<kubeconfig_path> or C<KUBECONFIG> is not "no
kubeconfig found": it dies as described at L</kubeconfig_path>, with no
in-cluster fallback, even when a service account token is mounted.

=head1 MERGING

C<KUBECONFIG> is a C<PATH>-style list of kubeconfig files, not a single path -
C<:>-separated everywhere except on Win32, where it is C<;>-separated, the same
separator Perl reports in C<$Config{path_sep}>. C<kubectl> merges every file in
that list into one configuration, and so does this module:

=over 4

=item * Clusters, contexts and users are unioned by name. The B<first> file
that defines a given name wins; later definitions of that same name are
discarded, they do not overwrite fields.

=item * C<current-context> comes from the first file in the list that sets one,
as does every other top-level key (C<apiVersion>, C<kind>, C<preferences>).

=item * Entries that name a file that does not exist are skipped silently,
which is what C<kubectl> does - a list assembled by a shell profile or by
C<direnv> routinely mentions files that are not there. So are empty entries, so
C</a::/b> and a trailing C<:> are harmless.

=item * Relative entries in the list itself are resolved against the current
working directory.

=back

If no file in the list exists, the configuration is empty and L</api> falls
back to in-cluster authentication exactly as it does for a single missing file.

=head2 Relative paths inside a kubeconfig

The file references an entry holds - C<certificate-authority> on a cluster,
C<client-certificate>, C<client-key> and C<tokenFile> on a user - are resolved
against the directory of the kubeconfig file that defines that entry, the way
C<kubectl> resolves them, and not against the current working directory.

With several files merged that directory is a property of the entry, not of the
configuration: a cluster that won from F</a/config> resolves its CA against
F</a> even when the current context came from F</b/config>. Resolution
therefore happens as each file is read, before anything is merged, so what
L</cluster>, L</user> and L</api> hand back are absolute paths that keep
pointing at the same file after a C<chdir>.

An absolute reference is passed through untouched, and so is the inline base64
of the C<*-data> fields, which names no file. A leading C<~> is not expanded -
it is an ordinary directory name, exactly as it is for C<kubectl>, and resolves
like any other relative path. An C<exec> plugin's C<command> is not a file
reference in this sense either: it is looked up in C<PATH> and is left alone.

=head1 HOW THE FILE IS READ

Each kubeconfig file is read as UTF-8 (a byte order mark is dropped) and parsed
as YAML by L<Kubernetes::REST::Kubeconfig::YAML>. A plain scalar stays the text
that was written - C<1.0> and C<0644> are not rewritten - and only C<true> and
C<false> become booleans and C<~>, C<null> and an empty value C<undef>.

=over 4

=item * With more than one YAML document in a file, only the first one is used,
as C<client-go> does. The others are not read for content, but the file must
still parse as YAML throughout.

=item * Four fields are booleans: C<preferences.colors>, a cluster's
C<insecure-skip-tls-verify> and C<disable-compression>, and an C<exec> block's
C<provideClusterInfo>. They are read the way C<kubectl> reads them, in the
YAML 1.1 spellings C<y Y yes Yes YES true True TRUE on On ON> for true and
C<n N no No NO false False FALSE off Off OFF> for false, plus C<1> and C<0>,
and come out as Perl booleans. C<insecure-skip-tls-verify: no> therefore
leaves certificate verification on. A field that is C<null> or absent stays
unset. Any other value - C<maybe>, C<2>, a list - is an error, not a C<true>.
No other field is read this way; a string C<no> or C<on> elsewhere, in an
C<exec> argument say, stays that string.

=back

A file that cannot be read fails with a C<croak> naming the file, and the
message never quotes the file's content, which holds tokens and keys:

=over 4

=item * C<kubeconfig is not UTF-8: FILE>

=item * C<kubeconfig is not valid YAML at line N, column M: FILE> (without the
position when the parser gave none)

=item * C<kubeconfig field FIELD is not a boolean: FILE>, where C<FIELD> is
C<preferences colors>, C<insecure-skip-tls-verify of cluster 'NAME'>,
C<disable-compression of cluster 'NAME'> or C<provideClusterInfo of user
'NAME'>

=back

An empty file, or one whose first document is not a mapping, is skipped like a
file that is not there.

=head1 TOKEN FILES AND ROTATION

Kubernetes rotates the files a token can come from. The kubelet replaces a
projected service account token well before it expires, and a client that read
the file once at startup would go on sending a token that has stopped being
valid while a good one sits in the file next to it.

A token that comes from a file - a user's C<tokenFile>, or the service account
token of the in-cluster fallback - is therefore not handed over as a fixed
string. L</api> builds a L<Kubernetes::REST::AuthTokenFile>, which reads the
file again whenever it has changed. There is no timer and no interval to
configure: the trigger is the file itself, and a client picks up a new token on
the first request after the rotation.

What "changed" means, and what it costs, is
L<Kubernetes::REST::AuthTokenFile/token>: one C<stat> per request, comparing
device, inode, size and modification time, so the C<..data> symlink swap the
kubelet performs is seen as the different file it is. A read that fails after a
successful one - the file gone for a moment mid-rotation - keeps the last good
token rather than breaking the client. Only the first read, when the client is
built, is fatal.

Set L</refresh_token_files> to false to switch this off. The token is then read
exactly once, when C<api()> builds the client, and never again: no C<stat> per
request, and the client stops working when that token expires, until something
builds it anew.

An inline C<token> in the kubeconfig is unaffected either way - there is no
file to watch, and it is used exactly as it is written.

A token from an C<exec> plugin is renewed by a different trigger, not by a
file: see L<Kubernetes::REST::AuthExec>, which runs the plugin again when the
C<expirationTimestamp> it reported comes near.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST> - Main API client

=item * L<Kubernetes::REST::Server> - Server configuration

=item * L<Kubernetes::REST::AuthToken> - Authentication credentials

=item * L<Kubernetes::REST::AuthTokenFile> - Token read from a file, re-read on change

=item * L<Kubernetes::REST::AuthExec> - Token from an exec plugin, renewed before it expires

=item * L<Kubernetes::REST::Kubeconfig::YAML> - The YAML reader behind this module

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
