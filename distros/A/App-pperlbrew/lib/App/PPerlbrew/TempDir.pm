package App::PPerlbrew::TempDir;
use strict;
use warnings;
use overload '""' => sub { $_[0]->{path} }, fallback => 1;

# Keep staged files in a private directory on the destination filesystem.
# mktemp creates it atomically; the creator owns cleanup, even after a fork.
sub new {
    my ($class, $parent) = @_;
    $parent = $ENV{TMPDIR} || '/tmp' unless defined $parent;
    open my $pipe, '-|', 'mktemp', '-d', '--', "$parent/.pperlbrew-XXXXXXXX" or die "mktemp: $!";
    local $/;
    my $path = <$pipe>;
    close $pipe or die "Cannot create a temporary directory in $parent\n";
    $path =~ s/\n\z//;
    return bless { path => $path, owner => $$, cleanup => 1 }, $class;
}

# During replacement, the old interpreter may temporarily live here.
sub unlink_on_destroy { $_[0]->{cleanup} = $_[1] }

sub write_atomic {
    my ($class, $parent, $name, $content, $mode) = @_;
    my $stage = $class->new($parent);
    my $tmp = "$stage/new";
    open my $fh, '>', $tmp or die "Cannot create $tmp: $!";
    print {$fh} $content or die "Cannot write $tmp: $!";
    close $fh or die "Cannot close $tmp: $!";
    chmod $mode, $tmp or die "Cannot set permissions on $tmp: $!";
    rename($tmp, "$parent/$name") or die "Cannot install $parent/$name: $!";
}

sub DESTROY {
    my ($self) = @_;
    return unless $self->{cleanup} && $self->{owner} == $$;
    local $?;
    system('rm', '-rf', '--', $self->{path}) == 0 or warn "Cannot clean up $self->{path}\n";
}

1;
