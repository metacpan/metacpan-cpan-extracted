package Test2::Mutation::Marks;
use v5.38;

# The file that the processes share when they try mutants at the same time. Each test file has two rows, with a byte
# for each mutant. The first one tells that a process has taken it, the second one that this test has noticed it.
# Test2::Mutation::Worker maps the file into its memory.
sub new ($class, $path, $tests, $ids) {
    my $self = bless { path => $path, count => scalar @$ids, rows => scalar @$tests }, $class;
    $self->{row_of}->@{@$tests}  = 0 .. $#$tests;
    $self->{number_of}->@{@$ids} = 0 .. $#$ids;
    open $self->{file}, '+>:raw', $path or die "$path: $!";
    $self->_write(0, "\0" x (2 * @$tests * @$ids));
    return $self;
}

sub _write ($self, $row, $bytes) {
    seek $self->{file}, $row * $self->{count}, 0 or die "$self->{path}: $!";
    print { $self->{file} } $bytes;
    $self->{file}->flush or die "$self->{path}: $!";
}

# Lines for Test2::Mutation::Worker
sub configuration ($self, $test) {
    return (
        [ 'share', $self->@{ qw(path count rows) }, $self->{row_of}{$test} ],
        map { [ 'number', $self->{number_of}{$_}, $_ ] } sort keys $self->{number_of}->%*,
    );
}

# While no process runs the test: all its mutants can be taken, without the ones that it has tried before
sub free ($self, $test, @tried) {
    my $taken = "\0" x $self->{count};
    # A file that was not loaded in the first run has no numbers
    substr $taken, $_, 1, "\1" for grep { defined } $self->{number_of}->@{@tried};
    $self->_write(2 * $self->{row_of}{$test}, $taken);
}

# While no process runs the test: what it has noticed does not count
sub forget ($self, $test) { $self->_write(2 * $self->{row_of}{$test} + 1, "\0" x $self->{count}) }

1;

__END__

=encoding utf-8

=head1 NAME

Test2::Mutation::Marks - What the processes that try mutants tell each other

=head1 DESCRIPTION

Used by L<Test2::Mutation>. Not to be used directly.

=cut
