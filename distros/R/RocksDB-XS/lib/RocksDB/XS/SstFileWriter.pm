package RocksDB::XS::SstFileWriter;
use strict;
use warnings;

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

sub new {
  my ($class, %args) = @_;
  RocksDB::XS::_known_args('option', \%args, 'options');
  return bless $class->_new(RocksDB::XS::_option_string($args{options})), ref $class || $class;
}

1;

=encoding utf8

=head1 NAME

RocksDB::XS::SstFileWriter - Write SST files for bulk loading

=head1 SYNOPSIS

  my $writer = RocksDB::XS::SstFileWriter->new(options => {compression => 'kZSTD'});
  $writer->open('data.sst');
  $writer->put(pack('Q>', $_), "value $_") for 1 .. 1_000_000;
  $writer->finish;

  $db->ingest(['data.sst']);

=head1 DESCRIPTION

Writes sorted data straight into an SST file that can be added to a database with L<RocksDB::XS/"ingest">, which is
much faster than regular writes for large imports. Keys must be added in strictly ascending order, otherwise an
C<InvalidArgument> error is thrown. Use the same options as the database, especially the same comparator and merge
operator. See L<Creating and Ingesting SST files|https://github.com/facebook/rocksdb/wiki/Creating-and-Ingesting-SST-files>.

=head1 METHODS

=head2 new

  my $writer = RocksDB::XS::SstFileWriter->new;
  my $writer = RocksDB::XS::SstFileWriter->new(options => \%options);

=head2 open

  $writer->open($file);

=head2 put

  $writer->put($key, $value);

=head2 merge

  $writer->merge($key, $operand);

Fails with C<NotSupported> if the writer was created without a C<merge_operator>. The column family the file is ingested
into needs the same one, see L<RocksDB::XS/"ingest">.

=head2 delete

  $writer->delete($key);

=head2 delete_range

  $writer->delete_range($start, $limit);

=head2 finish

  $writer->finish;

Completes the file. Files without entries cannot be finished.

=head2 file_size

  my $bytes = $writer->file_size;

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
