package Pheno::Ranker;

use strict;
use warnings;
use autodie;
use feature qw(say);
use File::Basename        qw(dirname);
use File::Spec::Functions qw(catfile);
use Term::ANSIColor       qw(:constants);
use Moo;
use Types::Standard qw(Int Enum Bool);
use File::ShareDir::ProjectDistDir qw(dist_dir);
use Pheno::Ranker::IO;
use Pheno::Ranker::Compare;
use Pheno::Ranker::Compare::Encoding qw(build_variable_index encode_records);
use Pheno::Ranker::Compare::Compact qw(compact_reference load_reference);
use Pheno::Ranker::Compare::Packed qw(prepare_cohort);
use Pheno::Ranker::Compare::Prepare qw(feature_matrix_stats);
use Pheno::Ranker::Metrics;
use Pheno::Ranker::Graph;
use Pheno::Ranker::Config;
use Pheno::Ranker::Context;
use Pheno::Ranker::Options;

use Exporter 'import';
our @EXPORT_OK = qw($VERSION write_json);

# Personalize warn and die functions
$SIG{__WARN__} = sub { warn BOLD YELLOW "Warn: ", @_, RESET };
$SIG{__DIE__}  = sub { die BOLD RED "Error: ", @_, RESET };

our $VERSION   = '1.10';
our $share_dir = $ENV{PHENO_RANKER_SHARE_DIR} // dist_dir('Pheno-Ranker');

# Set development mode
use constant DEVEL_MODE => 0;

my $default_config_file = catfile( $share_dir, 'conf', 'config.yaml' );

############################################
# Start declaring attributes for the class #
############################################

has 'config_file' => (
    is  => 'ro',
    isa =>
      sub { die "Config file '$_[0]' is not a valid file" unless -e $_[0] },
    default => $default_config_file,
);

has config => (
    is      => 'ro',
    lazy    => 1,
    default => sub { Pheno::Ranker::Config->new( file => shift->config_file ) },
);

has options => (
    is      => 'ro',
    lazy    => 1,
    default => sub {
        my $self = shift;
        return Pheno::Ranker::Options->new(
            config    => $self->config,
            share_dir => $share_dir,
        );
    },
);

has sort_by => (
    is  => 'ro',
    isa => Enum [qw(hamming jaccard)]
);

has similarity_metric_cohort => (
    is  => 'ro',
    isa => Enum [qw(hamming jaccard)]
);

has cohort_engine => (
    is  => 'ro',
    isa => Enum [qw(auto packed inverted)]
);

has run_summary => ( is => 'ro', init_arg => undef, writer => '_set_run_summary' );

has matrix_format => (
    is  => 'ro',
    isa => Enum [qw(dense mtx)]
);

has max_out => (
    is  => 'ro',
    isa => Int
);

has max_number_vars => (
    is  => 'ro',
    isa => Int
);

has max_matrix_records_in_ram => (
    is  => 'ro',
    isa => Int
);

has graph_min_weight => (
    is => 'ro',
);

has graph_max_weight => (
    is => 'ro',
);

has hpo_file => (
    is      => 'ro',
    isa     => sub { die "Error <$_[0]> is not a valid file" unless -e $_[0] },
);

has poi_out_dir => (
    is      => 'ro',
    isa     => sub { die "<$_[0]> dir does not exist" unless -d $_[0] },
);

has [qw/include_terms exclude_terms/] => (
    is  => 'ro',
    isa => sub {
        die "<--include_terms> and <--exclude_terms> must be an array ref\n"
          unless ref shift eq 'ARRAY';
    },
);

has cli => (
    is      => 'ro',
    isa     => Bool,
);

# Miscellaneous attributes
has [
    qw/target_file weights_file out_file include_hpo_ascendants
      retain_excluded_phenotypicFeatures align align_basename export export_basename export_compact
      gzip_exports log verbose age cytoscape_json graph_stats/
] => ( is => 'ro' );

has [qw/append_prefixes reference_files patients_of_interest/] => ( is => 'ro' );

has [qw/glob_hash_file ref_hash_file ref_binary_hash_file coverage_stats_file labels_file/]
  => ( is => 'ro' );

##########################################
# End declaring attributes for the class #
##########################################

around BUILDARGS => sub {
    my ( $orig, $class, @args ) = @_;
    my $args = $class->$orig(@args);
    return Pheno::Ranker::Options->defined_constructor_args($args);
};

sub BUILD {

    # BUILD: is an instance method that is called after the object has been constructed but before it is returned to the caller.
    # BUILDARGS is a class method that is responsible for processing the arguments passed to the constructor (new) and returning a hash reference of attributes that will be used to initialize the object.

    my $self = shift;
    die "--cohort-engine only works in cohort mode\n"
      if defined $self->{cohort_engine} && $self->{target_file};
    $self->config->apply_to($self) unless exists $self->{primary_key};
    $self->options->apply_to($self);

    if ( defined $self->{export_compact} ) {
        die "Choose either --export or --export-compact\n" if defined $self->{export};
        die "--export-compact requires an unweighted reference supplied with --reference\n"
          if defined $self->{weights_file} || $self->_has_precomputed_data;
        die "--export-compact cannot be combined with --patients-of-interest\n"
          if @{$self->{patients_of_interest}};
    }

    # Miscellaneous checks
    if ( @{ $self->{append_prefixes} } ) {
        die "<--append_prefixes> requires at least 2 cohort files!\n"
          unless @{ $self->{reference_files} } > 1;
        die "The number of items in <--r> and <--append-prefixes> must match!\n"
          unless @{ $self->{reference_files} } == @{ $self->{append_prefixes} };
    }
    if ( @{ $self->{patients_of_interest} } ) {
        die "<--patients-of-interest> must be used with <--r>\n"
          unless @{ $self->{reference_files} };
    }
    if ( $self->{matrix_format} eq 'mtx' ) {
        die "<--matrix-format mtx> only works in cohort mode\n"
          if $self->{target_file};
    }
}

# ============================================================
#  run method
# ============================================================
sub run {
    my $self = shift;
    $self->_set_run_summary({});

    # Labels belong to this run, including when reusing the module in one process.
    local %Pheno::Ranker::Compare::nomenclature;

    $self->_validate_output_directories;

    my ( $glob_hash, $ref_hash, $ref_binary_hash, $hash2serialize, $weight, $index );

    if ( $self->_has_precomputed_data ) {
        ( $glob_hash, $ref_hash, $ref_binary_hash, $hash2serialize, $index ) =
          $self->_load_precomputed_data;
    }
    else {
        my $ref_data = $self->_load_reference_cohort_data(
            $self->{reference_files},
            $self->{primary_key},
            $self->{append_prefixes}
        );

        return 1 if $self->_maybe_write_poi($ref_data);

        $weight = validate_json( $self->{weights_file} );
        $self->_maybe_load_hpo;

        ( $glob_hash, $ref_hash, $ref_binary_hash, $hash2serialize, $index ) =
          $self->_compute_cohort_metrics( $ref_data, $weight );
    }

    if ( defined $self->_export_prefix || $self->{verbose} || defined $self->{log} ) {
        my $stats = feature_matrix_stats( $glob_hash, $ref_hash );
        $hash2serialize->{coverage_stats}{feature_matrix} = $stats;
        $self->run_summary->{feature_matrix} = $stats;
        _print_feature_matrix($stats) if $self->{verbose};
    }

    # Capture reference labels before a patient can supply different labels
    # for the same keys. Compact exports never include the patient's data.
    my $ref_labels = defined $self->{export_compact} ? _export_labels($glob_hash) : undef;
    $self->_write_cohort_outputs($ref_binary_hash);
    $self->_maybe_process_patient(
        {
            weight          => $weight,
            variable_index  => $index,
            glob_hash       => $glob_hash,
            ref_hash        => $ref_hash,
            ref_binary_hash => $ref_binary_hash,
        },
        \$hash2serialize
    );
    $self->_maybe_export_hashes($hash2serialize, $ref_labels);

    return 1;
}

sub _print_feature_matrix {
    my ($stats) = @_;
    my $value = sub {
        my ( $key, $format ) = @_;
        return defined $stats->{$key} ? sprintf( $format, $stats->{$key} ) : 'n/a';
    };
    say "Reference records: $stats->{records}";
    say "Global variables: $stats->{global_variables}";
    say "Average variables per record: " . $value->('average_variables_per_record', '%.2f');
    say "Feature matrix density: " . $value->('density_percent', '%.4f%%');
    say "Average shared variables per pair: " . $value->('average_shared_variables_per_pair', '%.2f');
}

sub _validate_output_directories {
    my $self = shift;

    my $align_dir = defined $self->{align} ? dirname( $self->{align} ) : '.';
    die "Directory <$align_dir> does not exist (used with --align)\n"
      unless -d $align_dir;

    my $prefix = $self->_export_prefix;
    die "--gzip-exports requires --export or --export-compact\n"
      if $self->{gzip_exports} && !defined $prefix;
    if ( defined $prefix ) {
        my $compact = defined $self->{export_compact};
        my $option = $compact ? '--export-compact' : '--export';
        die "$option requires an output prefix\n" unless length $prefix;
        my $dir = dirname($prefix);
        die "Directory <$dir> does not exist (used with $option)\n" unless -d $dir;
        my $other = $prefix . ($compact ? '.ref_binary_hash.json' : '.ref_binary_hash.compact.json');
        die "Use separate prefixes for standard and compact exports: <$other> already exists\n"
          if -e $other || -e "$other.gz";
        # --prp prefers plain files. Never allow an older sibling to shadow
        # a new export, or combine a stale label file with new vectors.
        my $opposite = $self->{gzip_exports} ? '.json' : '.json.gz';
        for my $kind (qw(glob_hash ref_hash coverage_stats labels ref_binary_hash ref_binary_hash.compact)) {
            die "Use separate prefixes for plain and gzipped exports: <$prefix.$kind$opposite> already exists\n"
              if -e "$prefix.$kind$opposite";
        }
    }

    return 1;
}

sub _export_prefix {
    my ($self) = @_;
    return $self->{export_compact} if defined $self->{export_compact};
    return undef unless defined $self->{export};
    return $self->{export} || $self->{export_basename} || 'export';
}

sub _has_precomputed_data {
    my $self = shift;
    return defined $self->{glob_hash_file}
      && defined $self->{ref_hash_file}
      && defined $self->{ref_binary_hash_file}
      && defined $self->{coverage_stats_file};
}

sub _load_precomputed_data {
    my $self = shift;

    say "Using precomputed data" if $self->{verbose};

    my $glob_hash       = read_json( $self->{glob_hash_file} );
    my $ref_hash        = read_json( $self->{ref_hash_file} );
    my $ref_binary_hash = read_json( $self->{ref_binary_hash_file} );
    my $coverage_stats  = read_json( $self->{coverage_stats_file} );
    my $index;
    if ( $self->{ref_binary_hash_file} =~ /\.ref_binary_hash\.compact\.json(?:\.gz)?\z/ ) {
        ( $ref_binary_hash, $index ) = load_reference( $ref_binary_hash, $glob_hash, $ref_hash );
    }

    if (defined $self->{labels_file}) {
        my $labels = read_json($self->{labels_file});
        die "Precomputed labels must be a JSON object\n" unless ref($labels) eq 'HASH';
        for my $key (keys %$labels) {
            die "Precomputed label key is absent from the global vector: $key\n"
              unless exists $glob_hash->{$key};
            die "Precomputed labels must contain defined scalar values\n"
              if !defined($labels->{$key}) || ref($labels->{$key});
        }
        %Pheno::Ranker::Compare::nomenclature = %$labels;
    }

    $self->_add_attribute( 'format', $coverage_stats->{format} );

    my $hash2serialize = {
        glob_hash       => $glob_hash,
        ref_hash        => $ref_hash,
        ref_binary_hash => $ref_binary_hash,
        coverage_stats  => $coverage_stats,
    };

    return ( $glob_hash, $ref_hash, $ref_binary_hash, $hash2serialize,
        $self->{target_file} ? $index : undef );
}

sub _maybe_write_poi {
    my ( $self, $ref_data ) = @_;
    return 0 unless @{ $self->{patients_of_interest} };

    write_poi(
        {
            ref_data    => $ref_data,
            poi         => $self->{patients_of_interest},
            poi_out_dir => $self->{poi_out_dir},
            primary_key => $self->{primary_key},
            verbose     => $self->{verbose}
        }
    );

    return 1;
}

sub _maybe_load_hpo {
    my $self = shift;
    return 1 unless $self->{include_hpo_ascendants};

    my ( $nodes, $edges ) = parse_hpo_json( read_json( $self->{hpo_file} ) );
    $self->{nodes} = $nodes;
    $self->{edges} = $edges;

    return 1;
}

sub _write_cohort_outputs {
    my ( $self, $ref_binary_hash ) = @_;
    return 1 if $self->{target_file} && !$self->{cytoscape_json};

    # Share the prepared scorer across both writers, not the exported hashes.
    my $metric = $self->{similarity_metric_cohort};
    my $cohort = prepare_cohort( $ref_binary_hash, $metric, $self->{ref_binary_hash_file},
        $self->{cohort_engine} );
    $self->run_summary->{cohort_engine} = $cohort->{engine};
    $self->run_summary->{precomputed} = 'intersections' if $cohort->{cached_pairs};
    cohort_comparison( $ref_binary_hash, $self->_context, $cohort )
      unless $self->{target_file};
    return 1 unless $self->{cytoscape_json};

    my $graph = binary_hash2graph(
        {
            cohort           => $cohort,
            json             => $self->{cytoscape_json},
            graph_stats      => $self->{graph_stats},
            graph_min_weight => $self->{graph_min_weight},
            graph_max_weight => $self->{graph_max_weight},
            verbose          => $self->{verbose},
        }
    );
    if ( defined $self->{graph_stats} ) {
        cytoscape2graph(
            {
                graph   => $graph,
                output  => $self->{graph_stats},
                metric  => $metric,
                verbose => $self->{verbose},
            }
        );
    }
    return 1;
}

sub _maybe_process_patient {
    my ( $self, $computed, $hash2serialize_ref ) = @_;
    return 1 unless $self->{target_file};

    $self->_process_patient_data(
        {
            target_file     => $self->{target_file},
            primary_key     => $self->{primary_key},
            weight          => $computed->{weight},
            variable_index  => $computed->{variable_index},
            glob_hash       => $computed->{glob_hash},
            ref_hash        => $computed->{ref_hash},
            ref_binary_hash => $computed->{ref_binary_hash},
            align           => $self->{align},
            align_basename  => $self->{align_basename},
            out_file        => $self->{out_file},
            cli             => $self->{cli},
            verbose         => $self->{verbose},
        },
        $hash2serialize_ref
    );

    return 1;
}

sub _export_labels {
    my ($glob_hash) = @_;
    return {
        map { $_ => (exists $Pheno::Ranker::Compare::nomenclature{$_}
            ? $Pheno::Ranker::Compare::nomenclature{$_}
            : Pheno::Ranker::Compare::Remap::guess_label($_)) }
        keys %$glob_hash
    };
}

sub _maybe_export_hashes {
    my ( $self, $hash2serialize, $ref_labels ) = @_;
    if ( defined $self->{export_compact} ) {
        my %reference = map { $_ => $hash2serialize->{$_} } qw(glob_hash ref_hash coverage_stats);
        $reference{labels} = $ref_labels;
        $reference{'ref_binary_hash.compact'} =
          compact_reference( $reference{glob_hash}, $hash2serialize->{ref_binary_hash} );
        return serialize_hashes({ data => \%reference, export_basename => $self->{export_compact}, gzip => $self->{gzip_exports} });
    }
    return 1 unless defined $self->{export};

    # Patient exports store weights as JSON strings. Preserve that format
    # independently of whether the alignment CSV stringifies them.
    if ( $self->{target_file} ) {
        $_ = "$_" for values %{ $hash2serialize->{glob_hash} };
    }

    # Use the same feature keys and fallback as alignment; never alter vector data.
    $hash2serialize->{labels} = _export_labels($hash2serialize->{glob_hash});

    serialize_hashes({ data => $hash2serialize, export_basename => $self->_export_prefix, gzip => $self->{gzip_exports} });

    return 1;
}

# ============================================================
# Private method: _load_reference_cohort_data
# ------------------------------------------------------------
# Loads each reference cohort file, validates the primary_key,
# and then appends prefixes if needed.
# ============================================================
sub _load_reference_cohort_data {
    my ( $self, $reference_files, $primary_key, $append_prefixes ) = @_;

    # *** IMPORTANT ***
    # $ref_data is an array array where each element is the content of the file (e.g, [] or {})

    my $ref_data = [];
    for my $cohort_file ( @{$reference_files} ) {
        die "<$cohort_file> does not exist\n" unless -f $cohort_file;
        my $json_data = io_yaml_or_json(
            {
                filepath => $cohort_file,
                mode     => 'read'
            }
        );

        # Check for existence of primary_key otherwise die
        # Expected cases:
        #  - A) BFF/PXF (default  config) exists primary_key('id')
        #  - B) JSON    (default  config) exists primary_key('id') - i.e., OpenEHR
        #  - C) JSON    (external config) exists primary_key

        my $msg =
"Sorry, <$cohort_file> does not contain primary_key <$primary_key>. Are you using the right configuration file?\n";
        if ( ref $json_data eq ref [] ) {
            die $msg unless exists $json_data->[0]->{$primary_key};
        }
        else {
            die $msg unless exists $json_data->{$primary_key};
        }
        push @$ref_data, $json_data;
    }

    # In <inter-cohort> we join --cohorts into one but we rename the values of primary_key
    # NB: Re-using $ref_data to save memory

    $ref_data = append_and_rename_primary_key(
        {
            ref_data        => $ref_data,
            append_prefixes => $append_prefixes,
            primary_key     => $primary_key
        }
    );
    return $ref_data;
}

# ============================================================
# Private method: _compute_cohort_metrics
# ------------------------------------------------------------
# Computes cohort coverage statistics, restructures the data
# (e.g. PXF interpretations), and then creates the global and
# per-individual hashes along with their one-hot encoded version.
# ============================================================
sub _compute_cohort_metrics {
    my ( $self, $ref_data, $weight ) = @_;
    my $export = $self->{export};

    # We have to check if we have BFF|PXF or others (unless defined at config)
    $self->_add_attribute( 'format', check_format($ref_data) )
      unless defined $self->{format};

    my $context        = $self->_context;
    my $coverage_stats = coverage_stats(
        $ref_data,
        $context->{format},
        {
            retain_excluded_phenotypicFeatures =>
              $context->{retain_excluded_phenotypicFeatures}
        }
    );
    die
"--include-terms <@{$self->{include_terms}}> does not exist in the cohort(s)\n"
      unless check_existence_of_include_terms( $coverage_stats,
        $context->{include_terms} );

    # Restructure PXF
    restructure_pxf_interpretations( $ref_data, $context );

    # Discover the vocabulary and keep each record's flattened variables.
    my ( $glob_hash, $ref_hash ) =
      create_glob_and_ref_hashes( $ref_data, $weight, $context );

    # Sampling narrows the vocabulary, not the individual records.
    if ( keys %$glob_hash > $context->{max_number_vars} ) {
        die "--export-compact requires all reference variables; increase --max-number-vars to "
          . scalar(keys %$glob_hash) . " or use --export\n" if defined $self->{export_compact};
        $glob_hash = randomize_variables( $glob_hash, $context );
    }

    my $index           = build_variable_index( $glob_hash, $weight );
    my $ref_binary_hash = encode_records( $export, $index, $ref_hash );

    # Hashes to be serialized to JSON if <--export>
    my $hash2serialize = {
        glob_hash       => $glob_hash,
        ref_hash        => $ref_hash,
        ref_binary_hash => $ref_binary_hash,
        coverage_stats  => $coverage_stats
    };
    # Only patient mode needs the index again, to encode the target.
    return ( $glob_hash, $ref_hash, $ref_binary_hash, $hash2serialize,
        $self->{target_file} ? $index : undef );
}

# ============================================================
# Private method: _process_patient_data
# ------------------------------------------------------------
# Loads patient data from the target file, validates it,
# restructures interpretations, and then performs the patient
# to cohort comparison and ranking.
# ============================================================
sub _process_patient_data {
    my ( $self, $params, $hash2serialize_ref ) = @_;
    my $target_file     = $params->{target_file};
    my $primary_key     = $params->{primary_key};
    my $weight          = $params->{weight};
    my $glob_hash       = $params->{glob_hash};
    my $ref_hash        = $params->{ref_hash};
    my $ref_binary_hash = $params->{ref_binary_hash};
    my $align           = $params->{align};
    my $align_basename  = $params->{align_basename};
    my $out_file        = $params->{out_file};
    my $cli             = $params->{cli};
    my $verbose         = $params->{verbose};
    my $export          = $self->{export};
    my $context         = $self->_context;

    my $tar_data = array2object(
        io_yaml_or_json( { filepath => $target_file, mode => 'read' } ) );

    # The target file has to have $_->{$primary_key} otherwise die

    die
"Sorry, <$target_file> does not contain primary_key <$primary_key>. Are you using the right config file?\n"
      unless exists $tar_data->{$primary_key};
    restructure_pxf_interpretations( $tar_data, $context );

    # We store {primary_key} as a variable as it might be deleted from $tar_data (--exclude-terms id)

    my $tar_data_id = $tar_data->{$primary_key};
    my $tar_hash    = {
        $tar_data_id => remap_hash(
            {
                hash   => $tar_data,
                weight => $weight,
                self   => $context
            }
        )
    };

    # Precomputed references store the vocabulary, not the temporary index.
    my $index = $params->{variable_index}
      // build_variable_index( $glob_hash, $weight );
    my $tar_binary_hash = encode_records( $export, $index, $tar_hash );
    my (
        $results_rank,        $results_align, $alignment_ascii,
        $alignment_dataframe, $alignment_csv
      )
      = compare_and_rank(
        {
            glob_hash             => $glob_hash,
            sorted_keys_glob_hash => $index->{keys},
            ref_hash              => $ref_hash,
            tar_hash              => $tar_hash,
            ref_binary_hash       => $ref_binary_hash,
            tar_binary_hash       => $tar_binary_hash,
            weight                => $weight,
            self                  => $context
        }
      );
    say join "\n", @$results_rank if $cli;
    write_array2txt( { filepath => $out_file, data => $results_rank } );

    if ( defined $align ) {
        write_alignment(
            {
                align     => $align ? $align : $align_basename,
                ascii     => $alignment_ascii,
                dataframe => $alignment_dataframe,
                csv       => $alignment_csv
            }
        );
    }
    $$hash2serialize_ref->{tar_hash}        = $tar_hash;
    $$hash2serialize_ref->{tar_binary_hash} = $tar_binary_hash;
    $$hash2serialize_ref->{alignment_hash}  = $results_align if defined $align;
    return 1;
}

sub _add_attribute {
    my ( $self, $name, $value ) = @_;
    $self->{$name} = $value;
    return 1;
}

sub _context {
    my $self = shift;
    return Pheno::Ranker::Context->from_ranker($self);
}

1;

=pod

=head1 NAME

Pheno::Ranker - A module that performs semantic similarity in PXF/BFF data structures and beyond (JSON|YAML)
  
=head1 SYNOPSIS

 use Pheno::Ranker;

 # Create object
 my $ranker = Pheno::Ranker->new(
     {
         reference_files  => ['individuals.json'],
         out_file => 'matrix.txt'
     }
 );

 # Run it (output are text files)
 $ranker->run;

=head1 DESCRIPTION

We recommend using the included L<command-line interface|https://metacpan.org/dist/Pheno-Ranker/view/bin/pheno-ranker>.

For a better description, please read the following documentation:

=over

=item General:

L<https://cnag-biomedical-informatics.github.io/pheno-ranker>

=item Command-Line Interface:

L<https://github.com/CNAG-Biomedical-Informatics/pheno-ranker#readme>

=back

=head1 CITATION

The author requests that any published work that utilizes `Pheno-Ranker` includes a cite to the following reference:

Leist, I.C. et al., (2024). Pheno-Ranker: a toolkit for comparison of phenotypic data stored in GA4GH standards and beyond. _BMC Bioinformatics_. DOI: 10.1186/s12859-024-05993-2

=head1 AUTHOR

Written by Manuel Rueda, PhD. Info about CNAG can be found at L<https://www.cnag.eu>.

=head1 METHODS

There is only method named C<run>. See above the syntax.

For more information check the documentation:

L<https://cnag-biomedical-informatics.github.io/pheno-ranker>

=head1 COPYRIGHT

This PERL file is copyrighted. See the LICENSE file included in this distribution.

=cut
