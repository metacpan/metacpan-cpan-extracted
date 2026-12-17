package RO::Crate::Bio;
use v5.14;
use strict;
use warnings;
use Exporter qw(import);

our $VERSION = '0.0.1';
our @EXPORT_OK = qw(detect annotate checksum);

# ---------------------------------------------------------------------------
# Bioinformatics helpers: sniff common sequence/alignment/variant formats,
# map them to IANA media types and EDAM format ontology terms, and attach that
# metadata to a data entity. Detection uses the filename first, then magic
# bytes as a fallback / confirmation.
# ---------------------------------------------------------------------------

# format => { ext => [...], mime => ..., edam => EDAM format id, label => ... }
my %FORMAT = (
    fasta => { ext => [qw(fa fasta fna faa fas mfa)], mime => 'text/x-fasta',
               edam => 'format_1929', label => 'FASTA' },
    fastq => { ext => [qw(fq fastq)], mime => 'text/x-fastq',
               edam => 'format_1930', label => 'FASTQ' },
    sam   => { ext => [qw(sam)], mime => 'text/x-sam',
               edam => 'format_2573', label => 'SAM' },
    bam   => { ext => [qw(bam)], mime => 'application/x-bam',
               edam => 'format_2572', label => 'BAM' },
    cram  => { ext => [qw(cram)], mime => 'application/x-cram',
               edam => 'format_3462', label => 'CRAM' },
    vcf   => { ext => [qw(vcf)], mime => 'text/x-vcf',
               edam => 'format_3016', label => 'VCF' },
    bcf   => { ext => [qw(bcf)], mime => 'application/x-bcf',
               edam => 'format_3020', label => 'BCF' },
    bed   => { ext => [qw(bed)], mime => 'text/x-bed',
               edam => 'format_3003', label => 'BED' },
    gff   => { ext => [qw(gff gff3)], mime => 'text/x-gff3',
               edam => 'format_1975', label => 'GFF3' },
    gtf   => { ext => [qw(gtf)], mime => 'text/x-gtf',
               edam => 'format_2306', label => 'GTF' },
    newick=> { ext => [qw(nwk newick tree)], mime => 'text/x-nh',
               edam => 'format_1910', label => 'Newick' },
    nexus => { ext => [qw(nex nexus)], mime => 'text/x-nexus',
               edam => 'format_1912', label => 'Nexus' },
    phylip=> { ext => [qw(phy phylip)], mime => 'text/x-phylip',
               edam => 'format_1936', label => 'PHYLIP' },
    genbank=>{ ext => [qw(gb gbk genbank)], mime => 'text/x-genbank',
               edam => 'format_1936', label => 'GenBank' },
    csv   => { ext => [qw(csv)], mime => 'text/csv',
               edam => 'format_3752', label => 'CSV' },
    tsv   => { ext => [qw(tsv tab)], mime => 'text/tab-separated-values',
               edam => 'format_3475', label => 'TSV' },
    json  => { ext => [qw(json)], mime => 'application/json',
               edam => 'format_3464', label => 'JSON' },
    yaml  => { ext => [qw(yaml yml)], mime => 'application/yaml',
               edam => 'format_3750', label => 'YAML' },
);

my $EDAM_BASE = 'http://edamontology.org/';

# Build the extension -> format lookup once.
my %BY_EXT;
for my $fmt (keys %FORMAT) {
    $BY_EXT{$_} = $fmt for @{ $FORMAT{$fmt}{ext} };
}

# detect($path) -> hashref:
#   { format, label, encodingFormat (mime), edam (full URI), edam_id,
#     compression ('gzip'|'bgzf'|undef), filename }
# Returns undef when nothing is recognised.
sub detect {
    my ($path) = @_;
    return undef unless defined $path && length $path;

    (my $name = $path) =~ s{.*/}{};
    my $compression;

    # Peel a compression extension.
    if ($name =~ s/\.(gz|bgz|bgzf)\z//i) { $compression = 'gzip' }
    elsif ($name =~ s/\.(bz2)\z//i)      { $compression = 'bzip2' }
    elsif ($name =~ s/\.(zst|zstd)\z//i) { $compression = 'zstd' }

    my ($ext) = $name =~ /\.([^.]+)\z/;
    my $format = defined $ext ? $BY_EXT{ lc $ext } : undef;

    # Magic-byte confirmation / fallback for the common cases.
    if (-f $path) {
        my $magic = _sniff_magic($path);
        $format ||= $magic->{format};
        $compression = $magic->{compression}
            if !defined $compression && defined $magic->{compression};
        # BAM is bgzf-compressed under the hood; mark it.
        $compression = 'bgzf'
            if defined $format && $format eq 'bam' && !defined $compression;
    }

    return undef unless defined $format;
    my $spec = $FORMAT{$format};
    return {
        filename       => $name,
        format         => $format,
        label          => $spec->{label},
        encodingFormat => $spec->{mime},
        edam_id        => $spec->{edam},
        edam           => $EDAM_BASE . $spec->{edam},
        compression    => $compression,
    };
}

sub _sniff_magic {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return {};
    my $head = '';
    read $fh, $head, 512;
    close $fh;
    return {} unless length $head;

    # gzip / bgzf
    if (substr($head, 0, 2) eq "\x1f\x8b") {
        # bgzf has the BC extra subfield; good enough as a hint, not a proof.
        return { compression => 'gzip' };
    }
    return { format => 'bam' }  if substr($head, 0, 4) eq "BAM\x01";
    return { format => 'cram' } if substr($head, 0, 4) eq "CRAM";
    return { format => 'bcf' }  if substr($head, 0, 3) eq "BCF";
    return { format => 'vcf' }  if $head =~ /\A##fileformat=VCF/;
    return { format => 'sam' }  if $head =~ /\A\@(HD|SQ|RG|PG)\t/;
    if ($head =~ /\A>/)   { return { format => 'fasta' } }
    if ($head =~ /\A\@/)  { return { format => 'fastq' } }
    return {};
}

# Attach detected format metadata to an RO::Crate::Entity.
# encodingFormat becomes [ mime, {"@id"=>EDAM} ] so both a media type and the
# ontology term are recorded, which is the RO-Crate convention.
sub annotate {
    my ($entity, $path, %opt) = @_;
    my $info = detect($path // $entity->id) or return undef;
    my @enc = ($info->{encodingFormat}, { '@id' => $info->{edam} });
    $entity->set(encodingFormat => \@enc);
    $entity->set_default(name => $info->{filename});
    if ($info->{compression}) {
        $entity->set_default('contentCompression' => $info->{compression}) if $opt{compression};
    }
    return $info;
}

# checksum($path, $algo) -> (property_name, hex_digest)
# Core Digest::SHA covers sha1/sha256/sha384/sha512; md5 via core Digest::MD5.
sub checksum { goto &_checksum }

sub _checksum {
    my ($path, $algo) = @_;
    $algo = lc($algo // 'sha256');
    if ($algo eq 'md5') {
        require Digest::MD5;
        open my $fh, '<:raw', $path or return ();
        my $d = Digest::MD5->new;
        $d->addfile($fh);
        close $fh;
        return ('md5', $d->hexdigest);
    }
    my %bits = (sha1 => 1, sha256 => 256, sha384 => 384, sha512 => 512);
    my $bits = $bits{$algo} or return ();
    require Digest::SHA;
    my $d = Digest::SHA->new($bits);
    $d->addfile($path, 'b');
    # RO-Crate uses sha512 as the common default property name "sha512"
    return ($algo, $d->hexdigest);
}

1;

__END__

=head1 NAME

RO::Crate::Bio - bioinformatics format detection and checksums for RO-Crate

=head1 SYNOPSIS

    use RO::Crate::Bio qw(detect annotate);

    my $info = detect('reads/sample.fastq.gz');
    # { format => 'fastq', encodingFormat => 'text/x-fastq',
    #   edam => 'http://edamontology.org/format_1930',
    #   compression => 'gzip', ... }

    annotate($entity, 'reads/sample.fastq.gz');

=head1 DESCRIPTION

Recognises common sequence, alignment, variant and annotation formats (FASTA,
FASTQ, SAM/BAM/CRAM, VCF/BCF, BED, GFF/GTF, Newick, Nexus, and a few generic
tabular formats) from filename and magic bytes, maps them to IANA media types
and EDAM format-ontology terms, and attaches that metadata to a crate entity.

Checksums use core L<Digest::SHA> (and L<Digest::MD5> for C<md5>), so no extra
dependencies are required.

Nothing is exported by default; request the functions you need:

    use RO::Crate::Bio qw(detect annotate checksum);

=head1 FUNCTIONS

=over 4

=item detect($path)

Identifies the format of C<$path> from its filename extension, confirmed or
supplemented by magic bytes when the file exists on disk. Compression
extensions (C<.gz>, C<.bgz>, C<.bz2>, C<.zst>, ...) are recognised and peeled
off first. Returns C<undef> when nothing is recognised, otherwise a hashref:

    {
        filename       => 'sample.fastq',          # basename, compression peeled
        format         => 'fastq',                 # internal format key
        label          => 'FASTQ',                 # display label
        encodingFormat => 'text/x-fastq',          # IANA media type
        edam_id        => 'format_1930',           # EDAM term id
        edam           => 'http://edamontology.org/format_1930',
        compression    => 'gzip',                  # or undef
    }

=item annotate($entity, $path, %opt)

Detects the format of C<$path> (defaulting to the entity's C<@id>) and, when
recognised, annotates the L<RO::Crate::Entity>: C<encodingFormat> is set to a
list of the media type and a C<< {"@id"=>EDAM} >> reference (the RO-Crate
convention), and C<name> is defaulted to the filename. With
C<< compression => 1 >> a detected compression is recorded as
C<contentCompression>. Returns the detection hashref, or C<undef> if nothing was
recognised.

=item checksum($path, $algo)

Computes a digest of C<$path> and returns a two-element list of
C<($property_name, $hex_digest)> suitable for setting on an entity, e.g.
C<('sha256', '...')>. C<$algo> is one of C<sha1>, C<sha256> (default),
C<sha384>, C<sha512> or C<md5>. Returns an empty list if the algorithm is
unknown or the file cannot be read.

=back

=head1 AUTHOR

Andrea Telatin <andrea.telatin@quadram.ac.uk>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Quadram Institute Bioscience

This library is free software; you may redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file included with this
distribution for the full text.

=cut
