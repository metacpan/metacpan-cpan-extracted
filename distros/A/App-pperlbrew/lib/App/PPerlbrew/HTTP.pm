package App::PPerlbrew::HTTP;
use strict;
use warnings;
use 5.008;

use Exporter 'import';
use App::PPerlbrew::Util qw(shell_quote);
our @EXPORT_OK = qw(http_user_agent_program http_user_agent_command http_get http_download);

our $HTTP_VERBOSE = 0;
our $HTTP_USER_AGENT_PROGRAM;

my @clients = qw(curl wget fetch);

sub http_user_agent_program {
    unless ($HTTP_USER_AGENT_PROGRAM) {
        for my $client (@clients) {
            # Some wrappers deliberately return 127 to advertise that the
            # client is unavailable. BSD fetch may reject --version itself.
            my $status = system("$client --version >/dev/null 2>&1");
            next if $status == -1 || ($status >> 8) == 127;
            $HTTP_USER_AGENT_PROGRAM = $client;
            last;
        }
    }

    die "[ERROR] Cannot find a proper http user agent program. Please install curl or wget.\n"
        unless $HTTP_USER_AGENT_PROGRAM;
    die "[ERROR] Unrecognized http user agent program: $HTTP_USER_AGENT_PROGRAM. Expected @clients.\n"
        unless grep { $_ eq $HTTP_USER_AGENT_PROGRAM } @clients;
    return $HTTP_USER_AGENT_PROGRAM;
}

# Each path or URL is one argument even when it contains spaces or shell
# punctuation. All three clients support '-' as the output for a GET.
sub _request_argv {
    my ($purpose, $params) = @_;
    my $program = http_user_agent_program();
    my $output = $purpose eq 'download' ? "$params->{output}" : '-';
    my @args;
    if ($program eq 'curl') {
        @args = ($HTTP_VERBOSE ? '--verbose' : '--silent', '--location', '--fail', '-o');
    } elsif ($program eq 'wget') {
        @args = ($HTTP_VERBOSE ? '--verbose' : '--quiet', '-O');
    } else {
        @args = ('-o');
    }
    return ($program, @args, $output, $params->{url});
}

# Preserve the perlbrew helper's scalar and list results for callers that
# display a command. Transfers below execute the argument list directly.
sub http_user_agent_command {
    my @args = _request_argv(@_);
    my $command = join ' ', map { m{\A[\w./:=+%-]+\z} ? $_ : shell_quote($_) } @args;
    return wantarray ? ($args[0], $command) : $command;
}

sub http_download {
    my ($url, $path) = @_;
    die "ERROR: The download target < $path > already exists.\n" if -e $path || -l $path;

    my @command = _request_argv(download => { url => $url, output => $path });
    my $interrupted;
    local $SIG{TERM} = local $SIG{INT} = sub { $interrupted = 1 };
    my $status = system(@command);
    my $os_error = "$!";
    return 0 if !$interrupted && $status == 0;

    # Keep the original child status and errno across partial-file cleanup.
    if (-e $path) {
        unlink("$path") or die "Cannot remove partial download $path: $!";
    }
    return "ERROR: Interrupted." if $interrupted;
    return "ERROR: Failed to execute the command $command[0]: $os_error" if $status == -1;
    return "ERROR: $command[0] died from signal " . ($status & 127) if $status & 127;
    return "ERROR: $command[0] failed to download $url. Exit code: " . ($status >> 8);
}

sub http_get {
    my ($url, $header, $callback) = @_;
    $callback = $header if ref($header) eq 'CODE';
    my @command = _request_argv(get => { url => $url });
    open my $fh, '-|', @command or die "Cannot start $command[0]: $!";
    my $body = do { local $/; <$fh> };

    # EOF can follow a partial transfer. Only the child's exit status tells
    # us whether the body is complete enough to give to the caller.
    unless (close $fh) {
        my $status = $?;
        die "$command[0] failed while fetching $url (signal " . ($status & 127) . ").\n"
            if $status & 127;
        die "$command[0] failed while fetching $url (exit " . ($status >> 8) . ").\n";
    }
    return $callback ? $callback->($body) : $body;
}

1;
