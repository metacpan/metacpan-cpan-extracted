package PDL::ML::Agent::ToolRegistry;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Cwd qw(abs_path getcwd);
use Fcntl qw(O_WRONLY O_CREAT O_TRUNC);
use File::Basename qw(dirname basename);
use File::Spec;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        tools                     => {},
        approval_hook             => $args{approval_hook},
        allow_unapproved_mutating => $args{allow_unapproved_mutating} ? 1 : 0,
        max_output                => $args{max_output} // 16384,
    }, $class;
}

sub register {
    my ($self, %spec) = @_;
    my $name = $spec{name} or croak 'tool name required';
    my $exec = $spec{execute} or croak 'execute coderef required';
    $self->{tools}{$name} = {
        name         => $name,
        description  => $spec{description}  // '',
        input_schema => $spec{input_schema} // { type => 'object', properties => {} },
        mutating     => $spec{mutating}     ? 1 : 0,
        execute      => $exec,
    };
    return $self;
}

sub schemas {
    my ($self) = @_;
    return [
        map {
            my $t = $self->{tools}{$_};
            {
                name         => $t->{name},
                description  => $t->{description},
                input_schema => $t->{input_schema},
            };
        } sort keys %{ $self->{tools} }
    ];
}

sub execute {
    my ($self, $name, $args, $ctx) = @_;
    my $tool = $self->{tools}{$name};
    return { ok => 0, error => "Unknown tool '$name'" } unless $tool;

    if ($tool->{mutating}) {
        if ($self->{approval_hook}) {
            my $approved = $self->{approval_hook}->($name, $args // {});
            return { ok => 0, error => "Tool '$name' denied by approval hook" } unless $approved;
        } elsif (!$self->{allow_unapproved_mutating}) {
            return { ok => 0, error => "Mutating tool '$name' denied (no approval_hook configured)" };
        }
    }

    my ($res, $err);
    {
        local $@;
        $res = eval { $tool->{execute}->($args // {}, $ctx) };
        $err = $@;
    }
    if ($err) {
        return { ok => 0, error => '' . $err };
    }
    if (!ref($res) && defined($res) && length($res) > $self->{max_output}) {
        $res = substr($res, 0, $self->{max_output}) . "\n...[truncated]";
    }
    return { ok => 1, output => $res };
}

sub _norm_sep {
    my ($p) = @_;
    $p =~ s{\\}{/}g if $^O eq 'MSWin32';
    return $p;
}

sub _confine_path {
    my ($root, $raw_path, $must_exist) = @_;
    croak 'path required' unless defined $raw_path && length $raw_path;
    my $abs_root = abs_path($root) or croak "Invalid root directory '$root'";
    my $norm_root = _norm_sep($abs_root);
    my $cand = File::Spec->file_name_is_absolute($raw_path)
        ? $raw_path
        : File::Spec->catfile($abs_root, $raw_path);
    my $base = basename($cand);
    croak "Path '$raw_path' has disallowed trailing component '$base'"
        if $base eq '.' || $base eq '..';

    my $prefix = $norm_root eq '/' ? '/' : "$norm_root/";
    my $resolved;
    if ($must_exist) {
        croak "Symlink path '$raw_path' is not allowed" if -l $cand;
        $resolved = abs_path($cand);
        croak "Path not found: $raw_path" unless defined $resolved;
    } elsif (-e $cand || -l $cand) {
        croak "Symlink path '$raw_path' is not allowed" if -l $cand;
        $resolved = abs_path($cand);
        croak "Cannot resolve path: $raw_path" unless defined $resolved;
    } else {
        my $parent = abs_path(dirname($cand));
        croak "Parent directory not found for: $raw_path" unless defined $parent;
        my $norm_parent = _norm_sep($parent);
        if ($norm_parent ne $norm_root && index($norm_parent, $prefix) != 0) {
            croak "Path '$raw_path' escapes root directory '$abs_root'";
        }
        $resolved = File::Spec->catfile($parent, $base);
        croak "Symlink path '$raw_path' is not allowed" if -l $resolved;
    }
    my $norm_resolved = _norm_sep($resolved);
    if ($norm_resolved ne $norm_root && index($norm_resolved, $prefix) != 0) {
        croak "Path '$raw_path' escapes root directory '$abs_root'";
    }
    return $resolved;
}

sub register_core_tools {
    my ($self, %opts) = @_;
    my $root = $opts{root} // getcwd();
    $self->register(
        name         => 'read_file',
        description  => 'Read a text file within the configured root directory',
        mutating     => 0,
        input_schema => {
            type       => 'object',
            properties => { path => { type => 'string' } },
            required   => [ 'path' ],
        },
        execute      => sub {
            my ($args) = @_;
            my $path = _confine_path($root, $args->{path}, 1);
            open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
            local $/;
            my $c = <$fh>;
            close $fh;
            return $c;
        },
    );
    $self->register(
        name         => 'write_file',
        description  => 'Write a text file within the configured root directory',
        mutating     => 1,
        input_schema => {
            type       => 'object',
            properties => {
                path    => { type => 'string' },
                content => { type => 'string' },
            },
            required   => [ 'path', 'content' ],
        },
        execute      => sub {
            my ($args) = @_;
            my $path = _confine_path($root, $args->{path}, 0);
            my $nofollow = eval { Fcntl::O_NOFOLLOW() } // 0;
            sysopen(my $fh, $path, O_WRONLY | O_CREAT | O_TRUNC | $nofollow)
                or croak "Cannot write $path: $!";
            binmode($fh, ':raw');
            print {$fh} ($args->{content} // '');
            close $fh;
            return 'ok';
        },
    );
    return $self;
}

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Agent::ToolRegistry> (PDL::ML::Agent::ToolRegistry public interface).

=head2 register

=for ref

C<register> in L<PDL::ML::Agent::ToolRegistry> (PDL::ML::Agent::ToolRegistry public interface).

=head2 schemas

=for ref

C<schemas> in L<PDL::ML::Agent::ToolRegistry> (PDL::ML::Agent::ToolRegistry public interface).

=head2 execute

=for ref

C<execute> in L<PDL::ML::Agent::ToolRegistry> (PDL::ML::Agent::ToolRegistry public interface).

=head2 register_core_tools

=for ref

C<register_core_tools> in L<PDL::ML::Agent::ToolRegistry> (PDL::ML::Agent::ToolRegistry public interface).

=cut
