package Pheno::Ranker::Compare::Prepare;

use strict;
use warnings;
use feature qw(say);

use List::Util qw(shuffle);
use Pheno::Ranker::Compare::Remap qw(remap_hash);

use Exporter 'import';
our @EXPORT_OK = qw(create_glob_and_ref_hashes randomize_variables feature_matrix_stats);

sub create_glob_and_ref_hashes {
    my ( $array, $weight, $self, $nomenclature ) = @_;
    my $primary_key = $self->{primary_key};
    my $glob_hash   = {};
    my $ref_hash_flattened;

    my $count = 1;
    for my $element ( @{$array} ) {

        # For consistency, we obtain the primary_key for both BFF/PXF
        # from $_->{id} (not from subject.id)
        my $id = $element->{$primary_key}
          or die
"Sorry but the JSON document [$count] does not have the primary_key <$primary_key> defined\n";

        # Remapping hash
        say "Flattening and remapping <id:$id> ..." if $self->{verbose};

        my $ref_hash = remap_hash(
            {
                hash         => $element,
                weight       => $weight,
                self         => $self,
                nomenclature => $nomenclature,
            }
        );

        # Keep each record's own variables for encoding once the full set
        # of reference variables is known.
        $ref_hash_flattened->{$id} = $ref_hash;

        # Update only this record's keys in place. A new variable adds one
        # key; a repeated variable updates its weight without adding a column.
        # Rebuilding { %$glob_hash, %$ref_hash } here would copy every key
        # seen so far, even for a record with only a handful of variables.
        @{$glob_hash}{ keys %$ref_hash } = values %$ref_hash;

        # To keep track of array element indexes
        $count++;
    }
    return ( $glob_hash, $ref_hash_flattened );
}

sub feature_matrix_stats {
    my ( $glob, $records ) = @_;
    my $n = scalar keys %$records;
    my $width = scalar keys %$glob;

    # Each retained key represents one column before weighting. Sampling can
    # remove a column from the vocabulary without removing it from the records.
    # On its kth occurrence, this key is shared with k-1 earlier records.
    # Summing those contributions counts all shared variables in one pass,
    # without visiting every pair or counting the diagonal.
    my %frequency;
    my ( $active, $shared ) = ( 0, 0 );
    for my $record ( values %$records ) {
        for my $key ( keys %$record ) {
            next unless exists $glob->{$key};
            $shared += $frequency{$key}++;
            ++$active;
        }
    }

    return {
        records                           => $n,
        global_variables                  => $width,
        average_variables_per_record      => $n ? $active / $n : undef,
        density_percent                   => $n && $width ? 100 * $active / ( $n * $width ) : undef,
        average_shared_variables_per_pair => $n > 1 ? 2 * $shared / ( $n * ( $n - 1 ) ) : undef,
    };
}

sub randomize_variables {
    my ( $glob_hash, $self ) = @_;
    my $max  = $self->{max_number_vars};
    my $seed = $self->{seed};

    # set random seed
    srand($seed);

    # Randomize
    # NB:keys have to be sorted for srand to work!!!!
    # perl -MList::Util=shuffle -E 'srand 123; say shuffle 1 .. 5'
    my @items = ( shuffle sort keys %$glob_hash )[ 0 .. $max - 1 ];

    # Create a new hash with a hash slice
    my %new_glob_hash;
    @new_glob_hash{@items} = @{$glob_hash}{@items};

    # return reference
    return \%new_glob_hash;
}

1;
