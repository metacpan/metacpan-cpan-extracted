package Kubernetes::REST::CLI::Watch;
our $VERSION = '1.114';
# ABSTRACT: CLI for watching Kubernetes resources
use Moo;
# protect_argv => 0 so parsed options are removed from @ARGV, leaving the
# positional Kind as the first remaining element. bin/kube_watch reads the Kind
# with `shift @ARGV` after new_with_options; with the default protect_argv => 1
# the options stay in @ARGV and `kube_watch -n default Pod` would shift off '-n'
# instead of 'Pod'.
use MooX::Options protect_argv => 0;
use Encode ();
use JSON::MaybeXS;
use YAML::PP;
use POSIX qw(strftime);

with 'Kubernetes::REST::CLI::Role::Connection';


option namespace => (
    is => 'ro',
    format => 's',
    short => 'n',
    doc => 'Namespace to watch',
);


option output => (
    is => 'ro',
    format => 's',
    short => 'o',
    default => sub { 'text' },
    doc => 'Output format: text, json, yaml',
);


option timeout => (
    is => 'ro',
    format => 'i',
    short => 't',
    default => sub { 300 },
    doc => 'Server-side timeout per watch cycle (seconds)',
);


option event_type => (
    is => 'ro',
    format => 's',
    short => 'T',
    doc => 'Only show these event types (comma-separated)',
);


option label => (
    is => 'ro',
    format => 's',
    short => 'l',
    doc => 'Label selector',
);


option field => (
    is => 'ro',
    format => 's',
    short => 'f',
    doc => 'Field selector',
);


option names => (
    is => 'ro',
    format => 's',
    short => 'N',
    doc => 'Filter by resource name (Perl regex)',
);


option timestamp_format => (
    is => 'ro',
    format => 's',
    short => 'F',
    default => sub { 'datetime' },
    doc => 'Timestamp format: datetime, date, time, epoch, iso',
);


has _json => (
    is => 'ro',
    default => sub { JSON::MaybeXS->new->canonical->utf8 },
);

# The configuration IO::K8s's to_yaml uses: JSON booleans print as true and
# false, and a string YAML 1.1 would read as something else is quoted.
has _yaml => (
    is => 'lazy',
    init_arg => undef,
);

sub _build__yaml { YAML::PP->new(schema => [qw( JSON Core YAML1_1 )], boolean => 'JSON::PP') }

has _type_filter => (
    is => 'lazy',
    default => sub {
        my $self = shift;
        return {} unless $self->event_type;
        return { map { uc($_) => 1 } split /,/, $self->event_type };
    },
);

has _name_re => (
    is => 'lazy',
    default => sub {
        my $self = shift;
        return undef unless $self->names;
        my $re = eval { qr/${\$self->names}/ };
        die "Invalid --names regex '" . $self->names . "': $@\n" if $@;
        return $re;
    },
);

my %TS_FORMATS = (
    datetime => '%Y-%m-%d %H:%M:%S',
    date     => '%Y-%m-%d',
    time     => '%H:%M:%S',
    iso      => '%Y-%m-%dT%H:%M:%S%z',
);

sub _timestamp {
    my ($self) = @_;
    my $fmt = $self->timestamp_format;
    return time if $fmt eq 'epoch';
    my $strftime_fmt = $TS_FORMATS{$fmt}
        // die "Unknown --timestamp-format '$fmt' (use: datetime, date, time, epoch, iso)\n";
    return strftime($strftime_fmt, localtime);
}

sub run {
    my ($self, $kind) = @_;

    unless ($kind) {
        die "Usage: kube_watch [options] <Kind>\n"
            . "Run 'kube_watch --help' for options.\n";
    }

    my $rv;
    while (1) {
        $rv = eval {
            $self->api->watch($kind,
                # Defined and non-empty, not true: '0' is a namespace (k88).
                (defined $self->namespace && length $self->namespace
                                  ? (namespace       => $self->namespace) : ()),
                ($rv              ? (resourceVersion => $rv)              : ()),
                ($self->label     ? (labelSelector   => $self->label)    : ()),
                ($self->field     ? (fieldSelector   => $self->field)    : ()),
                timeout  => $self->timeout,
                on_event => sub { $self->_handle_event(@_) },
            );
        };
        if ($@) {
            if ($@ =~ /410 Gone/) {
                warn "Watch expired, re-listing...\n";
                $rv = undef;
                next;
            }
            die "Watch error: $@\n";
        }
        # Normal timeout, restart watch
    }
}


sub _handle_event {
    my ($self, $event) = @_;
    my $type = $event->type;

    # Type filter
    my $tf = $self->_type_filter;
    if (%$tf && !$tf->{$type}) {
        return;
    }

    # Name filter
    my $name_re = $self->_name_re;
    if ($name_re) {
        my $name = eval { $event->object->metadata->name }
            // $event->raw->{metadata}{name} // '';
        return unless $name =~ $name_re;
    }

    if ($self->output eq 'json') {
        print $self->_json->encode({
            type   => $type,
            object => $event->raw,
        }), "\n";
    } elsif ($self->output eq 'yaml') {
        print Encode::encode('UTF-8', $self->_yaml->dump_string({
            type   => $type,
            object => $event->raw,
        }));
        print "---\n";
    } else {
        $self->_print_text($event);
    }
}

sub _print_text {
    my ($self, $event) = @_;
    my $type = $event->type;
    my $ts = $self->_timestamp;
    my $obj = $event->object;

    if ($type eq 'ERROR') {
        my $msg  = $event->raw->{message} // 'unknown error';
        my $code = $event->raw->{code}    // '?';
        printf "%s  %-10s  ERROR(%s): %s\n", $ts, $type, $code, $msg;
        return;
    }

    my $name = eval { $obj->metadata->name }      // '?';
    my $ns   = eval { $obj->metadata->namespace }  // '';
    my $qualified = length $ns ? "$ns/$name" : $name;

    # Try to get a useful status hint
    my $hint = '';
    if ($obj->can('status')) {
        my $status = eval { $obj->status };
        if ($status) {
            $hint = eval { $status->phase } // '';
            if (!$hint && $status->can('readyReplicas')) {
                my $ready   = eval { $status->readyReplicas } // 0;
                my $desired = eval { $obj->spec->replicas }   // '?';
                $hint = "${ready}/${desired} ready";
            }
        }
    }

    printf "%s  %-10s  %-50s  %s\n", $ts, $type, $qualified, $hint;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::CLI::Watch - CLI for watching Kubernetes resources

=head1 VERSION

version 1.114

=head1 SYNOPSIS

    use Kubernetes::REST::CLI::Watch;

    my $watcher = Kubernetes::REST::CLI::Watch->new_with_options;
    $watcher->run($ARGV[0]);

=head1 DESCRIPTION

L<MooX::Options>-based class that powers the C<kube_watch> CLI tool. Uses L<Kubernetes::REST::CLI::Role::Connection> for shared kubeconfig/auth handling.

=head2 namespace

Namespace to watch. Omit for cluster-scoped resources or to watch all namespaces.

Short option: C<-n>

=head2 output

Output format: C<text> (default), C<json>, or C<yaml>.

Short option: C<-o>

=head2 timeout

Server-side timeout per watch cycle in seconds. Default: 300.

Short option: C<-t>

=head2 event_type

Comma-separated list of watch event types to show, e.g. C<ADDED,DELETED>.
Matched case-insensitively (values are uppercased before comparing) against
C<ADDED>, C<MODIFIED>, C<DELETED>, and C<ERROR>. Omit to show all event types.
C<BOOKMARK> events are consumed by L<Kubernetes::REST/watch> to advance the
resume point and never reach this filter, so listing them shows nothing.

Short option: C<-T>

=head2 label

Kubernetes label selector passed through as C<labelSelector>, e.g.
C<app=web,env=prod>.

Short option: C<-l>

=head2 field

Kubernetes field selector passed through as C<fieldSelector>, e.g.
C<status.phase=Running>.

Short option: C<-f>

=head2 names

Perl regular expression. Only events for resources whose C<metadata.name>
matches are printed; all others are silently skipped. Applied client-side,
after the event has already been received from the server.

Short option: C<-N>

=head2 timestamp_format

Timestamp format used in C<text> output. One of C<datetime> (C<%Y-%m-%d
%H:%M:%S>, the default), C<date>, C<time>, C<epoch> (seconds since the Unix
epoch), or C<iso>. Ignored for C<json>/C<yaml> output.

Short option: C<-F>

=head2 run

    $watcher->run($kind);

Watches resources of C<$kind>, printing each event as it arrives (formatted
per C<--output>). Calls L<Kubernetes::REST/watch> in an infinite loop: a
normal server-side timeout restarts the watch from the last seen
C<resourceVersion>, and a C<410 Gone> (the C<resourceVersion> has expired)
warns and restarts a fresh watch from scratch. Any other error is re-raised as
C<"Watch error: $@\n"> - the original message wrapped with that prefix, not
rethrown unchanged. Dies with a usage message if C<$kind> is missing. This
method never returns under normal operation - it is the entry point called by
C<bin/kube_watch>.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST/watch> - Watch API documentation

=item * L<Kubernetes::REST::CLI::Role::Connection> - Shared CLI options

=item * L<Kubernetes::REST::WatchEvent> - Watch event object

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
