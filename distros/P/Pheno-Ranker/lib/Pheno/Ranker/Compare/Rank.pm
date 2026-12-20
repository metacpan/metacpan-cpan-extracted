package Pheno::Ranker::Compare::Rank;

use strict;
use warnings;
use feature qw(say);

use JSON::XS;
use Pheno::Ranker::Metrics;
use Pheno::Ranker::Compare::Alignment qw(create_alignment);
use Pheno::Ranker::Compare::Compact qw(is_compact);
use Pheno::Ranker::Compare::Remap qw(guess_label);

use Exporter 'import';
our @EXPORT_OK = qw(compare_and_rank);

sub _overlap_counts {
    use feature 'bitwise';
    no warnings 'experimental::bitwise';
    my ( $ref, $tar ) = @_;
    die "The binary strings must have the same length"
      unless defined $ref && defined $tar && length($ref) == length($tar);

    # Use one bit per variable, even when weights expand the scoring vectors.
    # On strings of '0' and '1', OR leaves 0 only for 00, AND leaves 1 only
    # for 11. The dotted operators treat the vectors as strings, not numbers.
    my $absent = ( $ref |. $tar ) =~ tr/0//;
    my $shared = ( $ref &. $tar ) =~ tr/1//;
    return ( $absent, $shared );
}

sub compare_and_rank {
    my $arg             = shift;
    my $glob_hash       = $arg->{glob_hash};
    my $ref_hash        = $arg->{ref_hash};
    my $tar_hash        = $arg->{tar_hash};
    my $ref_binary_hash = $arg->{ref_binary_hash};
    my $tar_binary_hash = $arg->{tar_binary_hash};
    my $weight          = $arg->{weight};
    my $self            = $arg->{self};
    my $nomenclature    = $arg->{nomenclature} || {};
    my $sort_by         = $self->{sort_by};
    my $align           = $self->{align};
    my $max_out         = $self->{max_out};

    say "Performing COHORT(REF)-PATIENT(TAR) comparison"
      if ( $self->{debug} || $self->{verbose} );

    # Hash for compiling metrics
    my $score;

    # Hash for stats
    my $stat;

    # Load TAR binary string
    my ($tar) = keys %{$tar_binary_hash};
    my $tar_str_weighted =
      $tar_binary_hash->{$tar}{binary_digit_string_weighted};
    my $packed_score = is_compact($ref_binary_hash)
      ? $ref_binary_hash->patient_scorer($tar_str_weighted) : undef;

    # Load TAR number of vars
    my $target_vars = keys %{ $tar_hash->{$tar} };

    for my $key ( keys %{$ref_binary_hash} ) {    # No need to sort

        say "Comparing <id:$key> --- <id:$tar>" if $self->{verbose};
        if ( defined $self->{debug} && $self->{debug} > 1 ) {
            my $ref = $packed_score ? $ref_binary_hash->record($key) : $ref_binary_hash->{$key};
            say "REF:$ref->{binary_digit_string_weighted}\nTAR:$tar_str_weighted\n";
        }
        if ($packed_score) {
            @{$score->{$key}}{qw(hamming jaccard absent shared)} = $packed_score->($key);
        }
        else {
            my $ref_str_weighted = $ref_binary_hash->{$key}{binary_digit_string_weighted};

            # Jaccard uses weighted positions, not the distinct count used for coverage.
            $score->{$key}{hamming} = hd_fast( $ref_str_weighted, $tar_str_weighted );
            ( $score->{$key}{jaccard} ) =
              jaccard_similarity( $ref_str_weighted, $tar_str_weighted );
        }

        # Add values
        push @{ $stat->{hamming_data} }, $score->{$key}{hamming};
        push @{ $stat->{jaccard_data} }, $score->{$key}{jaccard};
    }

    # Stats are only computed once (no overhead)
    $stat->{hamming_stats} = add_stats( $stat->{hamming_data} );
    $stat->{jaccard_stats} = add_stats( $stat->{jaccard_data} );

    # Initialize a few variables
    my @headers = (
        'RANK',              'REFERENCE(ID)',
        'TARGET(ID)',        'FORMAT',
        'LENGTH',            'WEIGHTED',
        'HAMMING-DISTANCE',  'DISTANCE-Z-SCORE',
        'DISTANCE-P-VALUE',  'DISTANCE-Z-SCORE(RAND)',
        'JACCARD-INDEX',     'JACCARD-Z-SCORE',
        'JACCARD-P-VALUE',   'REFERENCE-VARS',
        'TARGET-VARS',       'INTERSECT',
        'INTERSECT-RATE(%)', 'COMPLETENESS(%)'
    );
    my $header  = join "\t", @headers;
    my @results = $header;
    my %info;
    my $length_align = length($tar_str_weighted);
    my $weight_bool  = $weight ? 'True' : 'False';
    my $tar_str      = $tar_binary_hash->{$tar}{binary_digit_string};
    my ( $sorted_keys, @labels, @dataframe, @alignments_ascii, @alignments_csv );
    if ( defined $align ) {
        # Labels and paths follow the same order used to encode the bits.
        $sorted_keys = $arg->{sorted_keys_glob_hash} // [ sort keys %$glob_hash ];
        @labels = map {
            exists $nomenclature->{$_} ? $nomenclature->{$_} : guess_label($_)
        } @$sorted_keys;
        die "Mismatch between variables and labels" if @$sorted_keys != @labels;

        push @alignments_csv, join ';',
          qw/id ref indicator tar weight hamming-distance json-path label/;
        push @dataframe, join ';', 'Id', @labels;
        push @dataframe, join ';', 'Id', @$sorted_keys;
        push @dataframe, join ';', qq/T|$tar/, ( split //, $tar_str );
    }

    # Sort %score by value and load results
    my $count = 1;
    $max_out++;    # to be able to start w/ ONE

    # Start loop
    for my $key (
        sort {
            $sort_by eq 'jaccard'           #
              ? $score->{$b}{$sort_by}
              <=> $score->{$a}{$sort_by}    # 1 to 0 (similarity)
              : $score->{$a}{$sort_by}
              <=> $score->{$b}{$sort_by}    # 0 to N (distance)
        } keys %$score
      )
    {

        my ( $n_00, $intersect, $alignment_str_ascii, $alignment_arr_csv );
        my $ref = $ref_binary_hash->{$key};
        if ( defined $align ) {
            $ref = $ref_binary_hash->record($key) if $packed_score;
            say "$count: Creating alignment <id:$key>" if $self->{verbose};
            ( $n_00, $alignment_str_ascii, $alignment_arr_csv, $intersect ) =
              create_alignment(
                {
                    ref_key               => $key,
                    ref_str_weighted      => $ref->{binary_digit_string_weighted},
                    tar_str_weighted      => $tar_str_weighted,
                    glob_hash             => $glob_hash,
                    sorted_keys_glob_hash => $sorted_keys,
                    labels                => \@labels
                }
              );
        }
        elsif ($packed_score) {
            ( $n_00, $intersect ) = @{$score->{$key}}{qw(absent shared)};
        }
        else {
            ( $n_00, $intersect ) = _overlap_counts( $ref->{binary_digit_string}, $tar_str );
        }

        # LENGTH subtracts the number of jointly absent variables from the
        # weighted vector length, just as when the full alignment is requested.
        my $length_align_corrected = $length_align - $n_00;

        #$estimated_average, $estimated_std_dev
        ( $stat->{hamming_stats}{mean_rnd}, $stat->{hamming_stats}{sd_rnd} ) =
          estimate_hamming_stats($length_align_corrected);

        # Compute a few stats
        my $hamming_z_score = z_score(
            $score->{$key}{hamming},
            $stat->{hamming_stats}{mean},
            $stat->{hamming_stats}{sd}
        );
        my $hamming_z_score_from_random = z_score(
            $score->{$key}{hamming},
            $stat->{hamming_stats}{mean_rnd},
            $stat->{hamming_stats}{sd_rnd}
        );

        #my $hamming_p_value =
        #  p_value( $score->{$key}{hamming}, $length_align_corrected );
        my $hamming_p_value_from_z_score =
          p_value_from_z_score($hamming_z_score);
        my $jaccard_z_score = z_score(
            $score->{$key}{jaccard},
            $stat->{jaccard_stats}{mean},
            $stat->{jaccard_stats}{sd}
        );
        my $jaccard_p_value_from_z_score =
          p_value_from_z_score( 1 - $jaccard_z_score );

        my $reference_vars = keys %{ $ref_hash->{$key} };
        my $intersect_rate =
          ( $target_vars == 0 ) ? 0 : ( $intersect / $target_vars ) * 100;
        my $completeness =
          ( $reference_vars == 0 ) ? 0 : ( $intersect / $reference_vars ) * 100;

        # Create a hash with formats
        my $format = {
            'RANK'          => { value => $count,          format => undef },
            'REFERENCE(ID)' => { value => $key,            format => undef },
            'TARGET(ID)'    => { value => $tar,            format => undef },
            'FORMAT'        => { value => $self->{format}, format => undef },
            'WEIGHTED'      => { value => $weight_bool,    format => undef },
            'LENGTH' => { value => $length_align_corrected, format => '%6d' },
            'HAMMING-DISTANCE' =>
              { value => $score->{$key}{hamming}, format => '%4d' },
            'DISTANCE-Z-SCORE' =>
              { value => $hamming_z_score, format => '%7.3f' },
            'DISTANCE-P-VALUE' =>
              { value => $hamming_p_value_from_z_score, format => '%12.7f' },
            'DISTANCE-Z-SCORE(RAND)' =>
              { value => $hamming_z_score_from_random, format => '%8.4f' },
            'JACCARD-INDEX' =>
              { value => $score->{$key}{jaccard}, format => '%7.3f' },
            'JACCARD-Z-SCORE' =>
              { value => $jaccard_z_score, format => '%7.3f' },
            'JACCARD-P-VALUE' =>
              { value => $jaccard_p_value_from_z_score, format => '%12.7f' },
            'REFERENCE-VARS' => { value => $reference_vars, format => '%6d' },
            'TARGET-VARS'    => { value => $target_vars,    format => '%6d' },
            'INTERSECT'      => { value => $intersect,      format => '%6d' },
            'INTERSECT-RATE(%)' =>
              { value => $intersect_rate, format => '%8.2f' },
            'COMPLETENESS(%)' => { value => $completeness, format => '%8.2f' }
        };

        # Serialize results
        my $tmp_str = join "\t", map {
            defined $format->{$_}{format}
              ? sprintf( $format->{$_}{format}, $format->{$_}{value} )
              : $format->{$_}{value}
        } @headers;
        push @results, $tmp_str;

        # To save memory only load if --align
        if ( defined $align ) {

            # Add all of the above to @alignments_ascii
            my $sep = ('-') x 80;
            push @alignments_ascii,
              qq/#$header\n$tmp_str\n$sep\n$$alignment_str_ascii/;

            # Add all of the above to @alignments_csv
            push @alignments_csv, @$alignment_arr_csv;

            # Add data to dataframe
            push @dataframe, join ';', qq/R|$key/,
              ( split //, $ref->{binary_digit_string} );

            # Add values to info
            $info{$key} = {
                  weighted => $weight_bool eq 'True'
                ? JSON::XS::true
                : JSON::XS::false,
                reference_id            => $key,
                target_id               => $tar,
                reference_binary_string =>
                  $ref->{binary_digit_string},
                target_binary_string =>
                  $tar_binary_hash->{$key}{binary_digit_string},
                reference_binary_string_weighted =>
                  $ref->{binary_digit_string_weighted},
                target_binary_string_weighted =>
                  $tar_binary_hash->{$key}{binary_digit_string_weighted},
                alignment_length   => $length_align_corrected,
                hamming_distance   => $score->{$key}{hamming},
                hamming_z_score    => $hamming_z_score,
                hamming_p_value    => $hamming_p_value_from_z_score,
                jaccard_similarity => $score->{$key}{jaccard},
                jaccard_z_score    => $jaccard_z_score,
                jaccard_p_value    => $jaccard_p_value_from_z_score,
                jaccard_distance   => 1 - $score->{$key}{jaccard},
                format             => $self->{format},
                alignment          => $$alignment_str_ascii,
                reference_vars     => $reference_vars,
                target_vars        => $target_vars,
                intersect          => $intersect,
                intersect_rate     => $intersect_rate,
                completeness       => $completeness
            };

        }

        $count++;
        last if $count == $max_out;
    }

    return \@results, \%info, \@alignments_ascii, \@dataframe, \@alignments_csv;
}

1;
