package App::fperlcritic::Server 0.006;

# ABSTRACT: Keep Perl::Critic loaded, and check each request in a child that was forked before it came

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use parent qw( Net::Server::SS::PreFork );

use Cpanel::JSON::XS         ();
use Cwd                      ();
use Encode                   ();
use File::Spec               ();
use IO::Select               ();
use List::Util               ();
use Net::Server::Proto::UNIX ();
use POSIX                    ();
use Readonly                 ();
use Server::Starter          ();
use Socket                   ();
use Term::ANSIColor          ();
use Time::HiRes              ();

use Perl::Critic            ();
use Perl::Critic::Document  ();
use Perl::Critic::Utils     ();
use Perl::Critic::Violation ();
use PPI::Document           ();

use App::fperlcritic         ();
use App::fperlcritic::Worker ();


# The most bytes of source that a request can have.
Readonly::Scalar my $MAX_SOURCE => 16_777_216;    # 16 MiB

# The most bytes that the line of a request can have.
Readonly::Scalar my $MAX_HEADER => 65_536;        # 64 KiB

# How many bytes of a request the server reads at a time.
Readonly::Scalar my $READ_SIZE => 65_536;

# How long a client has to send its request, in seconds.
Readonly::Scalar my $REQUEST_TIMEOUT => 30;

# How many profiles the parent keeps loaded.
Readonly::Scalar my $PROFILES => 8;

# How often the parent compares the stamps of its modules, in seconds.
Readonly::Scalar my $STAMP_INTERVAL => 5;

# How long the parent waits after it asked for a new server, before it asks
# again, in seconds.
Readonly::Scalar my $RESTART_WAIT => 300;

# The method of Perl::Critic::Config that gives the color of each severity.
Readonly::Hash my %COLOR_OF => (
    5 => 'color_severity_highest',
    4 => 'color_severity_high',
    3 => 'color_severity_medium',
    2 => 'color_severity_low',
    1 => 'color_severity_lowest',
);

# The options of Perl::Critic->new that a request can give.
Readonly::Hash my %CRITIC_OPTION => map { $_ => 1 } qw( -profile -severity -theme -include -exclude -force -top -only -single-policy -verbose );

# The configuration of Net::Server that this server needs: one request for
# each child, children that talk to the parent, and no lock around accept,
# since it listens on one socket.
# @returns HashRef  the defaults, which a caller of run can override
# @example my $defaults = App::fperlcritic::Server->default_values;
sub default_values {
    return {
        max_requests        => 1,
        min_servers         => 2,
        min_spare_servers   => 1,
        max_spare_servers   => 2,
        max_servers         => 8,
        child_communication => 1,
        serialize           => 'none',
        no_client_stdout    => 1,
        check_for_waiting   => 1,
        log_level           => 2,
        user                => $>,
        group               => $),
    };
}

# Wrap each socket that Server::Starter passes as a Unix socket, and refuse
# a TCP port.
# @returns Bool  true
# @throws  fatal when Server::Starter passes a TCP port, or a descriptor that cannot be opened
# @example $server->pre_bind;
sub pre_bind {
    my ($self) = @_;
    my $prop   = $self->{server};
    my %ports  = %{ Server::Starter::server_ports() };
    foreach my $path ( sort keys %ports ) {
        $self->fatal("fperlcritic-server listens only on a Unix socket, and was given $path") if !File::Spec->file_name_is_absolute($path);
        my $sock = Net::Server::Proto::UNIX->new;
        $sock->NS_port($path);
        $sock->NS_listen(Socket::SOMAXCONN);
        $sock->fdopen( $ports{$path}, 'r' ) or $self->fatal("Cannot open the socket $path: $!");
        push @{ $prop->{sock} }, $sock;
    }
    $prop->{multi_port} = 1 if @{ $prop->{sock} } > 1;
    return 1;
}

# Turn on the speedups, and record the stamps of the modules that are loaded.
# STDOUT goes to the null device, so that a terminal that started the server
# does not turn on the colors of a profile, which Perl::Critic reads from it.
# @returns Bool  true
# @throws  dies when STDOUT cannot be opened on the null device
# @example $server->post_bind_hook;
sub post_bind_hook {
    my ($self) = @_;
    open STDOUT, '>', File::Spec->devnull or die "Cannot send STDOUT to the null device: $!\n";    ## no critic (InputOutput::RequireBriefOpen PreferredModules) -- STDOUT itself, which IO::File cannot reopen
    'App::fperlcritic'->install;
    $self->{fperlcritic} = { critics => {}, used => {}, uses => 0, stamps => {}, checked => 0 };
    $self->_stamp_modules;
    return 1;
}

# Answer one request, in a child.
# @returns Bool  true
# @example $server->process_request;
sub process_request {
    my ($self) = @_;
    my $client = $self->{server}{client};
    my $json   = Cpanel::JSON::XS->new->canonical;
    my $send   = sub { $client->syswrite( $json->encode( $_[0] ) . "\n" ) };

    if ( !$self->_from_this_user($client) ) {
        $send->( { type => 'error', message => 'This server answers only the user that runs it' } );
        return 1;
    }
    my $request = eval { $self->_request($client) };
    if ( !$request ) {
        $send->( { type => 'error', message => $@ || 'No request' } );
        return 1;
    }

    # The parent sends HUP to a child that it still counts as waiting, which
    # this child exits after anyway, and Isolated would end the check for it.
    local $SIG{HUP} = 'IGNORE';
    my $result = eval {
        return _perl_files($request) if $request->{type} eq 'files';
        $self->_watched( $client, sub { $self->_critique($request) } );
    };
    $send->( $result // { type => 'error', message => "$@" } );
    return 1;
}

# Learn a profile that a child asked for.
# @param   child  GlobRef  the socket of the child
# @returns Bool  true
# @example $server->child_is_talking_hook($child);
sub child_is_talking_hook {
    my ( $self, $child ) = @_;

    # The socket of a child that exited can be closed before the parent reads.
    my $line = eval { $child->getline };
    return 1 if !defined $line;
    my $said = eval { Cpanel::JSON::XS->new->decode($line) };
    return 1 if ref $said ne 'HASH';

    my $state = $self->{fperlcritic};
    if ( ( $said->{type} // q{} ) eq 'used' && defined $said->{key} ) {
        $state->{used}{ $said->{key} } = ++$state->{uses};
        return 1;
    }
    return 1 if ( $said->{type} // q{} ) ne 'learn' || ref $said->{request} ne 'HASH';
    my $request = $said->{request};
    my $key     = _key($request);
    return 1 if !defined $key || $state->{critics}{$key};

    my $learned = eval { $self->_learn( $key, $request ); 1 };
    $self->log( 1, "Cannot load the profile of $request->{cwd}: $@" ) if !$learned;
    return 1;
}

# Every few seconds, ask whether a module changed on disk, and if one did,
# ask Server::Starter for a new server.
# @returns Bool  true
# @example $server->idle_loop_hook;
sub idle_loop_hook {
    my ($self) = @_;
    my $state  = $self->{fperlcritic} or return 1;
    my $now    = Time::HiRes::time();
    return 1 if $now - $state->{checked} < $STAMP_INTERVAL;
    $state->{checked} = $now;
    my $changed = $self->changed_module // return 1;
    $self->log( 1, "$changed changed, so this server asks for a new one" );
    $self->ask_for_restart;
    $state->{checked} = $now + $RESTART_WAIT;    # ask once, then wait for Server::Starter
    return 1;
}

# Ask Server::Starter, which is the parent of this process, to start a new
# server and stop this one.
# @returns Bool  true when the signal was sent
# @example $server->ask_for_restart;
sub ask_for_restart {
    return kill 'HUP', getppid;
}

# The first module whose file changed since this process loaded it.
# @returns Maybe[Str]  the path of the module, or undef when none changed
# @example my $changed = $server->changed_module;
sub changed_module {
    my ($self) = @_;
    my $stamps = $self->{fperlcritic}{stamps};
    foreach my $path ( sort keys %$stamps ) {
        my $now = App::fperlcritic::stamp($path) // q{};
        return $path if $now ne $stamps->{$path};
    }
    return;
}

# Whether the client is the user that runs the server.  Only Linux tells,
# through SO_PEERCRED.  Elsewhere the directory of the socket must keep
# other users out.
sub _from_this_user {
    my ( $self, $client ) = @_;
    my $option = eval { Socket::SO_PEERCRED() }                       // return 1;
    my $cred   = $client->getsockopt( Socket::SOL_SOCKET(), $option ) // return 0;
    my ( undef, $uid ) = unpack 'lll', $cred;
    return defined $uid && $uid == $<;
}

# The request of a client: its line of JSON, checked, with the source.
sub _request {
    my ( $self, $client ) = @_;
    my $deadline = Time::HiRes::time() + $REQUEST_TIMEOUT;
    my $select   = IO::Select->new($client);
    my $buffer   = q{};
    my $read     = sub {
        my $left = $deadline - Time::HiRes::time();
        die "The request did not arrive in time\n" if $left <= 0 || !$select->can_read($left);
        my $got = $client->sysread( $buffer, $READ_SIZE, length $buffer );
        die "Cannot read the request: $!\n"          if !defined $got;
        die "The client closed before its request\n" if !$got;
        return;
    };
    my $newline;
    while ( ( $newline = index $buffer, "\n" ) < 0 ) {
        die "The line of the request is too long\n" if length $buffer > $MAX_HEADER;
        $read->();
    }
    my $request = Cpanel::JSON::XS->new->decode( substr $buffer, 0, $newline + 1, q{} );
    _check_request($request);
    my $bytes = $request->{bytes} // 0;
    $read->() while length $buffer < $bytes;
    die "The request has more bytes than it said\n" if length $buffer > $bytes;
    $request->{source} = Encode::decode( 'UTF-8', $buffer, Encode::FB_CROAK() );
    return $request;
}

# Die with the reason when a request is not one that this server takes.
sub _check_request {
    my ($request) = @_;
    die "A request is a JSON object\n" if ref $request ne 'HASH';
    die "cwd must be an absolute directory\n"
      if !defined $request->{cwd} || ref $request->{cwd} || !File::Spec->file_name_is_absolute( $request->{cwd} ) || !-d $request->{cwd};
    my $type = $request->{type} // q{};
    if ( $type eq 'files' ) {
        die "paths must be a list of names\n"         if ref $request->{paths} ne 'ARRAY' || List::Util::any { !defined || ref } @{ $request->{paths} };
        die "A request of type files has no source\n" if $request->{bytes};
        return 1;
    }
    die "This server takes only a request of type critique or files\n" if $type ne 'critique';
    die "bytes must be a whole number up to $MAX_SOURCE\n"             if ( $request->{bytes} // q{} ) !~ m/\A\d+\z/xs || $request->{bytes} > $MAX_SOURCE;
    die "file must be a name\n"                                        if defined $request->{file}   && ref $request->{file};
    die "format must be text\n"                                        if defined $request->{format} && ref $request->{format};
    die "color must be true or false\n"                                if ref $request->{color}      && !Cpanel::JSON::XS::is_bool( $request->{color} );
    die "critic must be an object\n"                                   if defined $request->{critic} && ref $request->{critic} ne 'HASH';

    foreach my $option ( sort keys %{ $request->{critic} // {} } ) {
        die "This server does not take the option $option of Perl::Critic\n" if !$CRITIC_OPTION{$option};
    }
    return 1;
}

# Run the code, and stop it when the client closes the connection first.  A
# watcher waits for the end of the input from the client, which comes only
# when the client closes, and then signals this process.
sub _watched {
    my ( $self, $client, $code ) = @_;
    my $parent  = $$;
    my $watcher = fork // die "Cannot fork the watcher: $!\n";
    if ( !$watcher ) {
        my $got = $client->sysread( my $byte, 1 );
        kill 'TERM', $parent if defined $got && $byte eq q{};
        POSIX::_exit(0);
    }
    my @result = eval { $code->() };
    my $error  = $@;
    kill 'KILL', $watcher;
    waitpid $watcher, 0;
    die $error if !@result;
    return $result[0];
}

# Check the source of a request, with the Perl::Critic that the parent loaded
# for its key, or with one built here.
sub _critique {
    my ( $self, $request ) = @_;
    my ( $cwd, $name, $source ) = @{$request}{qw( cwd file source )};
    chdir $cwd or die "Cannot change to $cwd: $!\n";
    my $key   = _key($request) // die "The profile of the request cannot be read\n";
    my $state = $self->{fperlcritic};
    my $known = $state->{critics}{$key};
    my %told  = %$request;
    delete $told{source};
    $self->_tell_parent( $known ? { type => 'used', key => $key } : { type => 'learn', key => $key, request => \%told } );
    my $critic = $known // Perl::Critic->new( _critic_options($request) );

    my $doc        = _document( $critic, $source, $name, $cwd );
    my @violations = App::fperlcritic::Worker->new( critic => $critic )->critique($doc);

    Perl::Critic::Violation::set_format( $request->{format} // _format( $critic, $request->{several_files} ) );
    my $config = $critic->config;
    my $color  = $request->{color} // $config->color;
    return {
        type       => 'result',
        final      => Cpanel::JSON::XS::true(),
        loaded     => $known ? Cpanel::JSON::XS::true() : Cpanel::JSON::XS::false(),
        policies   => scalar $critic->policies,
        output     => join( q{}, map { $color ? _colored( $_, $config ) : "$_" } @violations ),
        violations => [ map { _violation($_) } @violations ],
    };
}

# A violation in the color that the profile gives its severity, as
# Perl::Critic::Command colors it, which has no public sub for it.
sub _colored {
    my ( $violation, $config ) = @_;
    my $method = $COLOR_OF{ $violation->severity };
    my $color  = $config->$method;
    my $string = "$violation";
    return $string if ( $color // q{} ) eq q{};
    my $terminator = chomp $string ? "\n" : q{};
    return Term::ANSIColor::colored( $string, $color ) . $terminator;
}

# The format of the violations of a check by the verbosity of its profile.
# perlcritic names the file in the default format when it checks several.
sub _format {
    my ( $critic, $several ) = @_;
    my $verbose = $critic->config->verbose;
    $verbose = $Perl::Critic::Utils::DEFAULT_VERBOSITY_WITH_FILE_NAME if $several && $verbose eq $Perl::Critic::Utils::DEFAULT_VERBOSITY;
    return Perl::Critic::Utils::verbosity_to_format($verbose);
}

# The Perl files that perlcritic checks for the paths of a request: each
# file as it is, and the Perl files under each directory.
sub _perl_files {
    my ($request) = @_;
    chdir $request->{cwd} or die "Cannot change to $request->{cwd}: $!\n";
    my @files;
    foreach my $path ( @{ $request->{paths} } ) {
        push @files, -d $path ? Perl::Critic::Utils::all_perl_files($path) : $path;
    }
    return { type => 'files', files => \@files };
}

# The document of a source, which Perl::Critic::Distribution reads in place
# of the file on disk, since the source can be unsaved.  The document keeps
# the name as the request gave it, as perlcritic prints it.  %f of a
# violation reads the name from the PPI document, which takes it only through
# the filename attribute that PPI itself sets when it reads a file.
sub _document {
    my ( $critic, $source, $name, $cwd ) = @_;
    my $ppi = PPI::Document->new( \$source, defined $name ? ( filename => $name ) : () ) or die 'PPI cannot parse the source: ' . PPI::Document->errstr . "\n";
    'Perl::Critic::Distribution'->use_document( File::Spec->rel2abs( $name, $cwd ), $ppi ) if defined $name && 'Perl::Critic::Distribution'->can('use_document');
    return Perl::Critic::Document->new(
        -source               => $ppi,
        '-filename-override'  => $name,
        '-program-extensions' => [ $critic->config->program_extensions_as_regexes ],
    );
}

# A violation as the protocol gives it.
sub _violation {
    my ($violation) = @_;
    return {
        policy      => $violation->policy,
        severity    => $violation->severity + 0,
        line        => $violation->line_number + 0,
        column      => $violation->column_number + 0,
        description => $violation->description,
        explanation => $violation->explanation,
    };
}

# Build the Perl::Critic of a key in this process, warm it with the file of
# the request, and replace the children that wait, so that they have it.
sub _learn {
    my ( $self, $key, $request ) = @_;
    my $state = $self->{fperlcritic};
    my $back  = Cwd::getcwd();
    my $critic;
    my ( $cwd, $name ) = @{$request}{qw( cwd file )};
    my $built = eval {
        chdir $cwd or die "Cannot change to $cwd: $!\n";
        $critic = Perl::Critic->new( _critic_options($request) );
        my $file = defined $name ? File::Spec->rel2abs( $name, $cwd ) : undef;
        if ( defined $file && -e $file ) {
            local $SIG{CHLD} = 'DEFAULT';
            App::fperlcritic::Worker->new( critic => $critic )->warm($file);
        }
        1;
    };
    my $error = $@;
    chdir $back if defined $back;
    die $error  if !$built;

    $state->{critics}{$key} = $critic;
    $state->{used}{$key}    = ++$state->{uses};
    my @by_use = sort { $state->{used}{$a} <=> $state->{used}{$b} } keys %{ $state->{critics} };
    foreach my $drop ( @by_use[ 0 .. $#by_use - $PROFILES ] ) {
        delete $state->{critics}{$drop};
        delete $state->{used}{$drop};
    }
    $self->_stamp_modules;
    $self->_replace_waiting;
    return 1;
}

# Ask each child that waits for a request to exit, so that the parent forks
# one in its place that has what the parent loaded since.
sub _replace_waiting {
    my ($self) = @_;
    my $children = $self->{server}{children} // {};
    foreach my $pid ( sort keys %$children ) {
        kill 'HUP', $pid if ( $children->{$pid}{status} // q{} ) eq 'waiting';
    }
    return 1;
}

# Tell the parent something, from a child.
sub _tell_parent {
    my ( $self, $message ) = @_;
    my $sock = $self->{server}{parent_sock} or return 0;
    return $sock->syswrite( Cpanel::JSON::XS->new->canonical->encode($message) . "\n" );
}

# Record the stamp of each module that is loaded and not recorded yet.
sub _stamp_modules {
    my ($self) = @_;
    my $stamps = $self->{fperlcritic}{stamps};
    foreach my $path ( grep { defined && !ref } values %INC ) {
        next if exists $stamps->{$path};
        $stamps->{$path} = App::fperlcritic::stamp($path) // q{};
    }
    return 1;
}

# The options of a request for Perl::Critic->new, with its profile made
# absolute.
sub _critic_options {
    my ($request) = @_;
    my %options   = %{ $request->{critic} // {} };
    $options{-profile} = File::Spec->rel2abs( $options{-profile}, $request->{cwd} ) if ( $options{-profile} // q{} ) ne q{};
    return %options;
}

# What decides the Perl::Critic of a request: its options, its directory,
# and the stamp of its profile file.  With no -profile, the stamp of each file
# that Perl::Critic::UserProfile looks for.  undef when the profile that the
# request names cannot be read.
sub _key {
    my ($request) = @_;
    my %options   = _critic_options($request);
    my $profile   = $options{-profile};
    my @stamps;
    if ( defined $profile ) {
        push @stamps, $profile ne q{} ? App::fperlcritic::stamp($profile) // return : q{};
    }
    else {
        my @looked = ( $ENV{PERLCRITIC}, File::Spec->catfile( $request->{cwd}, '.perlcriticrc' ), $ENV{HOME} && File::Spec->catfile( $ENV{HOME}, '.perlcriticrc' ) );
        foreach my $path (@looked) {
            push @stamps, ( $path // q{} ) ne q{} ? $path . q{=} . ( App::fperlcritic::stamp($path) // q{} ) : q{};
        }
    }
    return Cpanel::JSON::XS->new->canonical->encode( { critic => \%options, cwd => $request->{cwd}, stamps => \@stamps } );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Server - Keep Perl::Critic loaded, and check each request in a child that was forked before it came

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use App::fperlcritic::Server ();
    App::fperlcritic::Server->run;

=head1 DESCRIPTION

A check in a new process first loads Perl::Critic and every policy of its
profile, which takes longer than the check of a small file.  This server
loads them once, and keeps them loaded.

Run it under L<start_server>, which opens the socket, as
F<fperlcritic-server> does:

    start_server --path="$XDG_RUNTIME_DIR/fperlcritic.sock" -- fperlcritic-server

It is a L<Net::Server::SS::PreFork>, so L<Server::Starter> owns its socket,
and a C<HUP> to C<start_server> replaces the server while the socket stays
open.  A check that runs at that moment ends with no answer, as if the client
had canceled it, and the new server answers the next request.  It
listens only on a Unix socket, and it answers only a client of the user that
runs it.  It refuses to start on a TCP port, because a policy reads the files
of the distribution that it checks, with the rights of the server.

Each request runs in a child that the server forked before the request came,
and each child serves one request and exits.  So a check costs no fork and
no load, and what a policy remembers from one check never reaches the next.
Some policies keep an index of every sub of a distribution for the life of
their process, which would miss an edit to another file.

=head2 What the parent learns

The parent starts with no profile loaded.  A child that gets a request for
a profile that the parent does not have builds the L<Perl::Critic> itself, so
that request is as slow as a check in a new process.  The child then tells the parent,
which builds the same L<Perl::Critic>, warms it with the file of the request
as L<App::fperlcritic::Worker/warm> does, and replaces the children that wait,
so that the next request finds it loaded.  The parent keeps the last eight
profiles that the children asked for.

The key of a profile is everything that changes what L<Perl::Critic> loads:
the options of the request, the directory of the request, and the stamp of
the profile file.  An edit of the profile file gives it a new key.

=head2 When a module changes

The parent compares the stamp of each module that it loaded with the stamp
that the module had when it loaded, every few seconds.  When one changed, as
after an upgrade of a policy, the parent sends C<HUP> to C<start_server>,
which starts a new server and stops this one when its children finish.

=head1 METHODS

=head2 ask_for_restart

Ask Server::Starter, which is the parent of this process, to start a new server and stop this one.

Returns Bool, true when the signal was sent.

    $server->ask_for_restart;

=head2 changed_module

The first module whose file changed since this process loaded it.

Returns Maybe[Str], the path of the module, or undef when none changed.

    my $changed = $server->changed_module;

=head2 child_is_talking_hook(child)

Learn a profile that a child asked for.

=over 4

=item child

GlobRef - the socket of the child

=back

Returns Bool, true.

    $server->child_is_talking_hook($child);

=head2 default_values

The configuration of Net::Server that this server needs: one request for each child, children that talk to the parent, and no lock around accept, since it listens on one socket.

Returns HashRef, the defaults, which a caller of run can override.

    my $defaults = App::fperlcritic::Server->default_values;

=head2 idle_loop_hook

Every few seconds, ask whether a module changed on disk, and if one did, ask Server::Starter for a new server.

Returns Bool, true.

    $server->idle_loop_hook;

=head2 post_bind_hook

Turn on the speedups, and record the stamps of the modules that are loaded. STDOUT goes to the null device, so that a terminal that started the server does not turn on the colors of a profile, which Perl::Critic reads from it.

Returns Bool, true.

Dies when STDOUT cannot be opened on the null device.

    $server->post_bind_hook;

=head2 pre_bind

Wrap each socket that Server::Starter passes as a Unix socket, and refuse a TCP port.

Returns Bool, true.

Dies fatal when Server::Starter passes a TCP port, or a descriptor that cannot be opened.

    $server->pre_bind;

=head2 process_request

Answer one request, in a child.

Returns Bool, true.

    $server->process_request;

=head1 THE PROTOCOL

L<App::fperlcritic::Client> speaks this protocol, and
L<App::fperlcritic::Client/default_socket> says where the socket is by
default.  A client connects to the socket and sends one request: a line of
JSON, then the bytes of the source that the line says.

    {"type":"critique","bytes":1234,"cwd":"/path/to/checkout","file":"lib/Foo.pm",
     "critic":{"-profile":"/path/to/checkout/.perlcriticrc","-severity":3},
     "format":"%f:%l:%c:%m\n"}

=over

=item C<cwd>

An absolute directory.  The check runs there, so that a relative path in the
profile means what it means to C<perlcritic> in that directory.  Required.

=item C<file>

The name of the file that the source is, absolute or relative to C<cwd>.
Policies that read the name, and L<Perl::Critic::Distribution>, use it.
The violations name the file as the request does, as C<perlcritic> names it
as its command line does.  Optional.

=item C<bytes>

How many bytes of source follow the line, as UTF-8.  Required.

=item C<critic>

The options for L<Perl::Critic/new>.  The server takes C<-profile>,
C<-severity>, C<-theme>, C<-include>, C<-exclude>, C<-force>, C<-top>,
C<-only>, C<-single-policy> and C<-verbose>, and refuses any other.
C<-profile> is a path, absolute or relative to C<cwd>, or the empty string
for none.  Without it, Perl::Critic finds the profile as C<perlcritic> does,
from C<cwd>.

=item C<format>

The format of each violation in C<output>, as
L<Perl::Critic::Violation/set_format> takes it.  Without it, the format of the
C<-verbose> of the profile.

=item C<several_files>

True when the client checks more than one file.  Then the default format
names the file, as C<perlcritic> does for several files.  Optional.

=item C<color>

Whether C<output> has colors, as C<perlcritic --color>
gives them, by severity.  Without it, the C<color> of the profile decides, and no color
when the profile does not say.  Optional.

=back

The server answers with one line of JSON, and closes the connection:

    {"type":"result","final":true,"loaded":true,"policies":155,
     "output":"...","violations":[
      {"policy":"Perl::Critic::Policy::...","severity":3,"line":1,"column":1,
       "description":"...","explanation":"..."}]}

or C<{"type":"error","message":"..."}>.  C<final> is there for a later
version that sends the cheap policies first, in replies of their own.
C<loaded> says whether the profile was loaded before the request came, which
is what makes a check fast.  C<policies> is how many policies the check
ran.  C<perlcritic> refuses a check with no policies, and the server does
not.

A request of type C<files> asks which files C<perlcritic> checks for a list
of paths.  It has C<cwd> and C<paths>, and no source:

    {"type":"files","cwd":"/path/to/checkout","paths":["lib","bin/foo"]}

The answer gives each path that is not a directory as it is, and the Perl
files under each directory, as L<Perl::Critic::Utils/all_perl_files> finds
them:

    {"type":"files","files":["lib/Foo.pm","lib/Foo/Bar.pm","bin/foo"]}

A client that closes the connection before the answer cancels the check, and
the server stops it at once.  So a client must not shut down its side for
writing while it waits.

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::fperlcritic|App::fperlcritic>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
