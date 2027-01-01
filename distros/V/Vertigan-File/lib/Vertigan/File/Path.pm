=head1 NAME

Vertigan::File::Path - An OO interface with the function modules

=head1 VERSION

Version 0.0.7

=head1 SYNOPSIS

  use Vertigan::File::Path;

  my $p = Vertigan::File::Path->new('/etc/motd');
  my @lines = $p->slurp;
  $p->copy('/tmp/motd');                     # copy_file('/etc/motd', '/tmp/motd')

  my $d = Vertigan::File::Path->new('/data/reports');
  $d->make({ mode => 0750 });                # make_dir
  my @txt = $d->get({ files => '*.txt' });   # get_dir

  use Vertigan::File qw(path);               # or, for short
  my $t = path('?');                         # a new temporary directory
  my ($fh, $name) = $t->tmpfile;             # a new file in it
  $t->remove;                                # when you have finished with it

=head1 DESCRIPTION

Holds the path of a file or directory, and has a method for every function of
L<Vertigan::File> and L<Vertigan::File::Util>. A method calls the function with
the path as its first argument, followed by the arguments you give it, and
returns what the function returns. Options, errors and return values are
therefore those of the function, and are described with it.

A method has the name of its function without C<_file> or C<_dir> at the end:

  $p->read     read_file        $p->make      make_dir
  $p->write    write_file       $p->remove    remove_dir
  $p->copy     copy_file        $p->get       get_dir
  $p->move     move_file        $p->lock      lock_file
  $p->touch    touch_file       $p->unlock    unlock_file
  $p->clear    clear_file       $p->close     close_file

Two others have a new name: L</fromHash> is C<hash2file>, and L</toHash> is
C<file2hash>.

=head1 METHODS

=cut

package Vertigan::File::Path;
use v5.16;
use warnings;
use Carp qw(croak);
use Vertigan::File ();
use Vertigan::Logging qw(error);

our $VERSION = '0.0.7';

# One unit with Vertigan::File for Carp, so an error in new reports the line
# of the program that called it
our @CARP_NOT = qw(Vertigan::File);

=head2 new

  my $p = Vertigan::File::Path->new($path);  # any file or directory
  my $p = Vertigan::File::Path->new('?');    # a new temporary directory

Takes a path and returns the object. L<Vertigan::File/path> is a shorter way to
write it. The path is kept as it is given, and
doesn't have to exist. C<'?'> makes a new directory with a unique name, which
only you can use (mode 0700), and holds its path. It is made in the directory
that C<tmpdir({ prefer =E<gt> 'mem' })> finds, which is in memory
(F</dev/shm>) where the system has one (see L<Vertigan::File::Util/tmpdir>).
If it can't be made, the error is reported and it returns undef. A missing or
empty path croaks. For a file that is really called F<?>, use C<'./?'>.

B<NB: >The directory that C<'?'> makes is not removed for you, when the object 
goes or when the program ends. Call C<< $p->remove >> when you have finished 
with it: in F</dev/shm> what is left takes up memory until the system restarts.

=cut

sub new {
my ($class, $path) = @_;
croak "new: please supply a path, or '?' for a new temporary directory" unless (defined $path && length $path);
if ($path eq '?') {
	my $base = Vertigan::File::tmpdir({ prefer => 'mem' });
	return undef unless (defined $base);   # tmpdir has reported why
	$path = $base . Vertigan::File::dir_sep() . Vertigan::File::unique_name();
	# Not make_dir, which accepts a directory that is already there: in a shared
	# directory that could be someone else's
	unless (mkdir $path, 0700) { error "can't create $path: $!"; return undef; }
}
my $self = { PATH => $path };
return bless $self, (ref $class || $class);
}

=head2 path

  my $path = $p->path;

Returns the path. C<move> moves the file but doesn't change this.

=cut

sub path { return $_[0]{'PATH'}; }

# A path object stringifies to its path, so it can be passed where a file name
# is wanted (for example as the destination of copy or move).
use overload '""' => sub { $_[0]{'PATH'} }, 'eq' => sub { "$_[0]" eq "$_[1]" }, fallback => 1;

=head2 Methods that use the path

  $p->read(@args);       # read_file($path, @args)
  $p->copy($to);         # copy_file($path, $to)

C<atomic_open check_path clean_path clear close copy deltree dot_lock
dot_unlock file_write filename_parts burp get get_mode lock make
move open4read open4write read remove safe_cat slurp tmpfile touch unlock
write>

C<safe_cat> and C<tmpfile> create a file in the path, so it must be a
directory. A function that takes several paths still does:
C<< $p->touch($other) >> touches both.

=cut

# Each wrapper leaves by goto, so the function sees the caller's context and
# reports the caller's line, as if it had been called directly
for my $name (qw(atomic_open check_path clean_path clear_file close_file copy_file deltree dot_lock
	dot_unlock file_write filename_parts burp get_dir get_mode lock_file make_dir move_file
	open4read open4write read_file remove_dir safe_cat slurp tmpfile touch_file unlock_file write_file)) {
	(my $method = $name) =~ s/_(?:file|dir)\z//;
	no strict 'refs';
	my $func = \&{"Vertigan::File::$name"};
	*{$method} = sub { my $self = shift; unshift @_, $self->{'PATH'}; goto &{$func}; };
}

=head2 fromHash

  $p->fromHash(\%hash);              # hash2file(\%hash, $path)
  $p->fromHash(\%hash, '=');         # hash2file(\%hash, $path, '=')

Writes a hash to the file, one key and value to a line, with
L<Vertigan::File/hash2file>. L</toHash> reads it back.

=cut

sub fromHash {
my ($self, $hash) = (shift, shift);
unshift @_, $hash, $self->{'PATH'};
goto &Vertigan::File::hash2file;
}

=head2 toHash

  my %hash = $p->toHash;             # file2hash($path)
  my %hash = $p->toHash('=');        # file2hash($path, '=')
  $p->toHash(\%hash, '=');           # file2hash($path, \%hash, '=')

Reads a file of keys and values, one pair to a line, with
L<Vertigan::File/file2hash>. The separator is a regular expression.

=cut

sub toHash {
my $self = shift;
unshift @_, $self->{'PATH'};
goto &Vertigan::File::file2hash;
}

=head2 Methods that don't use the path

  $p->tmpdir('myprog');              # tmpdir('myprog')
  $p->file_default(tries => 10);     # for the whole program, not this object

C<dir_sep file_default pwd tmpdir unique_name>

These functions don't work on a path, so they get only the arguments you
give, and can also be called on the class.

=cut

for my $name (qw(dir_sep file_default pwd tmpdir unique_name)) {
	no strict 'refs';
	my $func = \&{"Vertigan::File::$name"};
	*{$name} = sub { shift; goto &{$func}; };
}

sub END {
}

1;		# Return valid for require and use statements
__END__

=head1 SEE ALSO

L<Vertigan::File>, L<Vertigan::File::Util>, L<Path::Tiny>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2026 Steven Vertigan. All rights reserved.

This program is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=head1 AUTHOR

Steven Vertigan, <F<steven@vertigan.au>>

=cut

# vim: ts=2 sts=2 sw=2 noet:
