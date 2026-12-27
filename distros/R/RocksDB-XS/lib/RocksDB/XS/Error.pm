package RocksDB::XS::Error;
use strict;
use warnings;

use overload '""' => \&to_string, bool => sub {1}, fallback => 1;

sub code    { shift->{code} }
sub file    { shift->{file} }
sub line    { shift->{line} }
sub message { shift->{message} }

sub to_string {
  my $self = shift;
  return "$self->{message} at $self->{file} line $self->{line}.\n";
}

# Called from C. Reports the first caller outside of RocksDB::XS, like Carp, so errors point at user code even when
# they pass through one of our Perl wrappers.
sub _caller {
  my $i = 0;
  my ($file, $line);
  while (my @frame = caller($i++)) {
    ($file, $line) = @frame[1, 2];
    last unless $frame[0] =~ /^RocksDB::XS(?:::|$)/;
  }
  return ($file // '?', $line // 0);
}

sub _croak {
  my $message = shift;
  my ($file, $line) = _caller();
  die "$message at $file line $line.\n";
}

sub _throw {
  my ($code, $message) = @_;
  my ($file, $line)    = _caller();
  die bless {code => $code, message => $message, file => $file, line => $line}, __PACKAGE__;
}

1;

=encoding utf8

=head1 NAME

RocksDB::XS::Error - A RocksDB error

=head1 SYNOPSIS

  eval { $txn->commit };
  if (my $err = $@) {
    die $err unless ref $err && $err->code eq 'Busy';
    warn 'Conflict: ' . $err->message . "\n";
  }

=head1 DESCRIPTION

Errors reported by RocksDB are thrown as objects of this class. They stringify like a normal C<die> message, so
code that does not care about the details does not need to change.

=head1 METHODS

=head2 code

  my $code = $err->code;

The kind of error, one of C<NotFound>, C<Corruption>, C<NotSupported>, C<InvalidArgument>, C<IOError>,
C<MergeInProgress>, C<Incomplete>, C<ShutdownInProgress>, C<TimedOut>, C<Aborted>, C<Busy>, C<Expired>,
C<TryAgain>, C<CompactionTooLarge> and C<ColumnFamilyDropped>. Anything newer RocksDB versions might add is
C<Unknown>. They correspond to the codes of RocksDB's
L<Status|https://github.com/facebook/rocksdb/blob/main/include/rocksdb/status.h>.

=head2 message

  my $message = $err->message;    # "IO error: While lock file: mydb/LOCK: ..."

The message from RocksDB.

=head2 file

  my $file = $err->file;

=head2 line

  my $line = $err->line;

Where the failing method was called from.

=head2 to_string

  my $string = $err->to_string;    # also "$err"

The message with location, like C<die>.

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
