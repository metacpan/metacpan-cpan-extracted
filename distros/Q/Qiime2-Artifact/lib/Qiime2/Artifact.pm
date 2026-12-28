package Qiime2::Artifact;
#ABSTRACT: A parser for Qiime2 artifact files

use 5.014;
use warnings;
use autodie;
use Carp qw(confess);
use Cwd qw();
use Term::ANSIColor qw(:constants);
use Data::Dumper;
use YAML::PP;
use IO::Uncompress::Unzip qw($UnzipError);
use File::Basename;

$Qiime2::Artifact::VERSION = '0.16.0';

use constant {
    VALID_PARAMETERS => {
        'filename' => 'Path to the artifact',
        'debug'    => 'Enable debug mode (not implemented)',
        'verbose'  => 'Enable verbose mode (not implemented)'
    }
};

sub _crash($ $);

sub new {
    my ($class, $args) = @_;

    # Check for misspelled parameters
    for my $parameter (keys %{ $args }) {
      _crash(undef, "Parameter <$parameter> is not a valid Qiime2::Artifact->new() attribute.\nValid options: " .
        join(', ', sort keys %{+VALID_PARAMETERS})) unless VALID_PARAMETERS->{$parameter};
    }


    my $abs_path = Cwd::abs_path($args->{filename});

   	# Check supplied filename (abs_path uses the filesystem and return undef if file not found)
    _crash undef, "Filename not found: $args->{filename}" unless defined $abs_path;

    my $self = {

        filename_arg  => $args->{filename},
        debug         => $args->{debug} // 0,
        verbose       => $args->{verbose} // 0,
        filename      => $abs_path,
    };


    my $object = bless $self, $class;

    _verbose($self, "Loading $args->{filename}");
    _debug($self, "Debug: $self->{debug}; Verbose: $self->{verbose}", $args);

    _read_artifact($object);
    _debug($self, "$args->{filename} loaded");

    return $object;
}


sub _read_artifact {
	my ($self) = @_;

  # Initialize attributes
  $self->{visualization} = 0  ;
  $self->{_contents} = {};

	if (not defined $self->{filename}) {
		_crash $self, "_read_artifact: filename not defined $self";
	}

  _crash $self, "$self->{filename} is not a ZIP file"
    unless _is_zip($self->{filename});

  my $zip = IO::Uncompress::Unzip->new($self->{filename});
  _crash $self, "$self->{filename} is not a ZIP file: $UnzipError"
    unless defined $zip;

  my $artifact_id;
	my @artifact_data;
	my %artifact_parents;

  my $status = 1;
  while ($status > 0) {
    my $header = $zip->getHeaderInfo();
    my $name = (ref($header) eq 'HASH') ? $header->{Name} : undef;
    my $skip = 1;
    if (defined $name and $name !~ m{/$}) {
      $skip = 0;
      my ($id, $root, @path) = split /\//, $name;

      _crash $self, "$self->{filename} is not a valid artifact:\n  \"{id}/directory/data\" structure expected, found:\n  \"$name\"" unless (defined $root);
      my $stripped_path = $root;
      $stripped_path.= '/' . join('/', @path) if ($path[0]);

      if (! defined $artifact_id) {
        $artifact_id = $id;
      } elsif ($artifact_id ne $id) {
        _crash $self, "Artifact format error: Artifact $self->{filename} has multiple roots ($artifact_id but also $id).\n";
      }
      if ($root eq 'data') {
        if (basename($stripped_path) eq 'index.html') {
          $self->{visualization} = 1;
        }
        push(@artifact_data, basename($stripped_path));
      } else {
        # Cache metadata/provenance entries to avoid reopening the archive
        my $content = '';
        my $buffer;
        while (1) {
          my $read = $zip->read($buffer);
          last if $read <= 0;
          $content .= $buffer;
        }
        $self->{_contents}->{$stripped_path} = $content;

        if ($root eq 'provenance' and defined $path[0] and $path[0] eq 'artifacts') {
          $artifact_parents{$path[1]}++;
        }
      }
    }
    $status = $zip->nextStream();
  }

  _crash $self, "Error reading ZIP file $self->{filename}: $UnzipError"
    if $status < 0;

  $self->{data} = \@artifact_data;

  if (not defined $self->{data}[0]) {
    _crash($self, "No data found in artifact $self->{filename}");
  }
  $self->{id} = $artifact_id;
  my $auto = _YAMLLoad( $self->_getArtifactText($self->{id} .'/provenance/action/action.yaml') , $self->{id} .'/provenance/action/action.yaml' );
  $self->{parents}->{self} = $auto->{action};

  _crash($self, "No self parent") if (not defined $self->{parents}->{self});

  for my $key (keys %artifact_parents) {    # key=fa0cb712-1940-4971-9e7c-a08581e948ed
    my $parent = $self->_get_parent($key);
    $self->{parents}->{$key} = $parent;
  }


  $self->{ancestry} = _getAncestry($self);
  $self->{version} = 'Unknown';
  $self->{version} = 'archive';

  my $root_version = _getArtifactText($self, $self->{id}.'/VERSION') // '';
  $self->{version} = $1 if ($root_version=~/framework:\s*\"?(.+)\"?/);
  $self->{archive} = $1 if ($root_version=~/archive:\s*\"?(.+)\"?/);
  $self->{loaded} = 1;
  $self->{parents_number} = scalar( keys %{ $self->{parents} } ) - 1  ;

}

sub _is_zip {
  my ($file) = @_;
  open my $fh, '<:raw', $file or return 0;
  my $magic;
  my $read = read($fh, $magic, 4);
  close $fh;
  return 0 unless defined $read and $read == 4;
  return ($magic eq "PK\x03\x04" or $magic eq "PK\x05\x06" or $magic eq "PK\x07\x08") ? 1 : 0;
}


sub _getAncestry {
  my ($self) = @_;
  my @output;
  my %found = ();

  # Direct parents
  #$output->{objects}[0] = [ $self->{id} ];
  $output[0] = [ $self->{id} ];

  $self->{imported} = 0;
  if ($self->{parents}->{self}->{type} eq 'import' ) {
      $self->{imported} = 1;

  }


  # Hack for taxonomy.qzv
  if ($self->{parents}->{self}->{type} eq 'visualizer') {
        for my $hash (@{ $self->{parents}->{self}->{parameters} }) {
          if (defined $hash->{input} ) {
            my ($id) = split /:/, $hash->{input};
            push @{$output[1]}, $id if (defined $id);
          }
        }
  }

  for my $input (@{$self->{parents}->{self}->{inputs}}) {

     for my $key (sort keys %{ $input }) {
       push @{ $output[1] }, $$input{ $key } if (defined $$input{ $key });
     }
  }

  # Loop
  my $parents = 1;

  while ($parents) {
    $parents = 0;
    my $last_index = $#output;
    for my $item ( @{ $output[$last_index] } ) {


      if ( defined $self->{parents}->{$item}->{from} ) {
        $parents++;
        foreach my $child ( @{ $self->{parents}->{$item}->{from} } ) {
          if (defined $child) {
            push( @{ $output[$last_index + 1 ] }, $child) unless $found{$child};
            $found{$child}++;
          }
        }
      } else {
        $parents = 0;
      }
    }
  }
  return \@output;
}

sub _get_parent {
  my ($self, $key) = @_;
  my $parent;

  my $metadata;
  my $action;
  # metadata= [id]/provenance/artifacts/[key]/metadata.yaml
  my $metadata_file = $self->{id} . "/provenance/artifacts/" . $key . '/metadata.yaml';
  $metadata = _YAMLLoad( $self->_getArtifactText($metadata_file), $metadata_file );

  # action = [id]/provenance/artifacts/[key]/action/action.yaml
  my $action_file = $self->{id} . "/provenance/artifacts/" . $key . '/action/action.yaml';
  $action = _YAMLLoad( $self->_getArtifactText($action_file), $action_file );

  $parent->{metadata} = $metadata;

  $parent->{action} = $action->{action};


  for my $input (@{$action->{action}->{inputs}}) {
      for my $key (sort keys %{ $input }) {
        push @{ $parent->{from} }, $$input{ $key };
      }
  }

  return $parent;
}

sub _getArtifactText {
  my ($self, $file) = @_;

  return $self->{_contents}->{$file} if exists $self->{_contents}->{$file};
  return undef unless _is_zip($self->{filename});

  my $zip = IO::Uncompress::Unzip->new($self->{filename});
  return undef unless defined $zip;

  my $status = 1;
  while ($status > 0) {
    my $header = $zip->getHeaderInfo();
    my $name = (ref($header) eq 'HASH') ? $header->{Name} : undef;
    if (defined $name and $name eq $file) {
      my $content = '';
      my $buffer;
      while (1) {
        my $read = $zip->read($buffer);
        last if $read <= 0;
        $content .= $buffer;
      }
      return $content;
    }
    $status = $zip->nextStream();
  }

  return undef;
}


sub get {
  my ($self, $key) = @_;
  
  # Check if key exists in object
  return $self->{$key} if defined $self->{$key};
  
  # Key doesn't exist, throw error with available keys for guidance
  my @available_keys = grep { $_ !~ /^_/ && defined $self->{$_} } keys %$self;
  my $available = join(', ', sort @available_keys);
  
  _crash($self, "<$key> is not an attribute of this Artifact. Available keys: $available");
}

sub extract_file {
    my ($self, $data_file, $target_path) = @_;
    
    # Check if the artifact is properly loaded
    _crash($self, "Artifact not loaded") unless defined $self->{loaded};
    
    # Validate parameters
    _crash($self, "Missing data_file parameter") unless defined $data_file;
    _crash($self, "Missing target_path parameter") unless defined $target_path;
    
    # Construct the internal path within the artifact
    my $internal_path = "$self->{id}/data/$data_file";
    
    # Debug output
    _verbose($self, "Extracting $internal_path to $target_path");

    my $zip = IO::Uncompress::Unzip->new($self->{filename});
    _crash($self, "Failed to open artifact: $self->{filename}: $UnzipError")
      unless defined $zip;

    my $found = 0;
    my $status = 1;
    while ($status > 0) {
      my $header = $zip->getHeaderInfo();
      my $name = (ref($header) eq 'HASH') ? $header->{Name} : undef;
      if (defined $name and $name eq $internal_path) {
        $found = 1;
        open my $fh, '>', $target_path;
        binmode $fh;
        my $buffer;
        while (1) {
          my $read = $zip->read($buffer);
          last if $read <= 0;
          print $fh $buffer;
        }
        close $fh;
        last;
      }
      $status = $zip->nextStream();
    }

    _crash($self, "Failed to extract file: $data_file (not found in artifact)") unless $found;

    # Debug output if successful
    _debug($self, "Successfully extracted $data_file to $target_path") if $self->{debug};

    return 1;  # Return success
}

sub get_bib {
    my ($self) = @_;
    
    # Check if the artifact is properly loaded
    _crash($self, "Artifact not loaded") unless defined $self->{loaded};
    
    # Initialize variables
    my $citations_file = $self->{id} . '/provenance/citations.bib';
    my $bib_content;
    
    # Try to get bibliography content
    eval {
        # Get the content of citations.bib from the zip file
        $bib_content = $self->_getArtifactText($citations_file);
    };
    
    if ($@) {
        # Handle error if file extraction fails
        _verbose($self, "Error extracting bibliography: $@");
        return undef;
    }
    
    # Check if we got any content
    if (!defined $bib_content || length($bib_content) == 0) {
        _verbose($self, "No bibliography found in $citations_file");
        return undef;
    }
    
    # Debug output if enabled
    _debug($self, "Bibliography extracted from $citations_file", $bib_content) if $self->{debug};
    
    # Store bibliography in object for future reference
    $self->{bibliography} = $bib_content;
    
    return $bib_content;
}


sub _debug {
  my ($self, $msg, $data, $opt) = @_;
  return 0 unless defined $self->{debug} && $self->{debug} != 0;
  
  say STDERR GREEN, BOLD, '> ', $self->{debug}, ' ', RESET, $msg;
  say STDERR Dumper $data if defined $data;
  
  return 1;
}

sub _verbose {
  my ($self, $msg, $opt) = @_;
  return 0 unless $self->{verbose} || $self->{debug};
  
  say STDERR '# Qiime2::Artifact # ', RESET, $msg;
  
  return 1;
}



sub _YAMLLoad {
  my ($string, $info) = @_;
  
  unless (defined $string && length($string)) {
    _crash undef, "YAML string empty or undefined: unexpected error";
  }
  
  my $ypp = YAML::PP->new( schema => [qw( + Catchall )] );
  my $result = eval { $ypp->load_string($string) };
  
  if ($@) {
    _crash undef, "YAMLLoad failed on string $info:\n" . 
                 "-" x 48 . "\n$string\n" . 
                 "Error: $@";
  }
  
  return $result;
}


sub _crash($ $) {
  my ($self, $msg) = @_;
  
  chomp($msg);
  $msg =~ s/\n/\n /g;
  
  my $error_header = defined $self ? '[Qiime2::Artifact ERROR]' : '[Qiime2::Reader ERROR]';
  
  if (!defined $self || $self->{verbose} || $self->{debug}) {
    print STDERR BOLD RED " $error_header", RESET, "\n";
    print STDERR RED " $msg\n ", '-' x 64, "\n", RESET;
    confess();
  } else {
    confess("$error_header $msg\n");
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Qiime2::Artifact - A parser for Qiime2 artifact files

=head1 VERSION

version 0.16.0

=head1 Wiki

This module is a work-in-progress and the documentation of the API can
be found in the GitHub wiki: L<https://github.com/telatin/qiime2tools/wiki/>.

=head1 Synopsis

  use Qiime2::Artifact;

  my $artifact = Qiime2::Artifact->new( {
        filename => 'tree.qza'
    } );

  print "Artifact_ID: ",  $artifact->{id};

=head1 Methods

=over 4

=item B<new()>

Load artifact from file. Parameters are:

=over 4

=item I<filename> (path, required)

Path to the artifact file to be imported (typical extensions are qza and qzv, but they are not enforced)

=item I<verbose> (bool)

Enable verbose reporting (for developers)

=back

=item B<get($key)>

Return the C<$artifact->{$key}>, and throws an error if the error is not found.

=item B<extract_file($data_file, $target_path)>

Extracts a specific file from the artifact's data directory to a specified path.

Parameters:
    - $data_file: The name of the file within the artifact's data directory
    - $target_path: The full path where the file should be extracted to

Returns:
    - 1 on success
    - Dies with an error message on failure

Example:

  $artifact->extract_file('taxonomy.tsv', '/path/to/extracted/taxonomy.tsv');

=item B<get_bib()>

Extracts and returns the bibliography information from the QIIME2 artifact.
The bibliography is stored in BibTeX format within the artifact's zip file
at C<{uuid}/provenance/citations.bib>.

Returns:
    - The content of the bibliography file if found
    - undef if no bibliography is found or if extraction fails

Example:

  my $bib = $artifact->get_bib();
  print $bib if defined $bib;

=back

=head1 Artifact object

=over 4

See L<https://github.com/telatin/qiime2tools/wiki/Attributes> for API documentation

=back

=head1 AUTHOR

Andrea Telatin <andrea@telatin.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Andrea Telatin.

This is free software, licensed under:

  The MIT (X11) License

=cut
