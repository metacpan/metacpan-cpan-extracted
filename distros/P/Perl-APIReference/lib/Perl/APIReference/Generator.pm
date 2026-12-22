package Perl::APIReference::Generator;

use 5.006;
use strict;
use warnings;
use Carp qw/croak/;
use Pod::Eventual::Simple;
use Perl::APIReference;

our $VERSION = '0.26';

my %NON_API_SECTIONS = map { $_ => 1 } (
  'NAME',
  'DESCRIPTION',
  'AUTHORS',
  'AUTHOR',
  'SEE ALSO',
  'COPYRIGHT',
  'LICENSE',
);

sub parse {
  shift if @_ and defined $_[0] and $_[0] eq __PACKAGE__;
  my %args = @_;
  my $perl_version = $args{perl_version};
  croak("Bad perl version '$perl_version'")
    if not defined $perl_version or $perl_version !~ /^5/;
  my $file = $args{file};
  croak("Bad input file")
    if not defined $file or not -e $file;

  my $output = Pod::Eventual::Simple->read_file($file);
  croak("Failed to parse POD")
    if not defined $output;

  my $entries = _get_entries($output);

  return Perl::APIReference->_new_from_parse(
    perl_version => $perl_version,
    index => $entries,
  );
}

sub _extract_item_name {
  my ($content) = @_;
  return unless defined $content;
  my ($line) = $content =~ /([^\r\n]+)/;
  return unless defined $line;

  $line =~ s/^\s+//;
  $line =~ s/\s+$//;
  # Strip trailing X<...> index tags if present on the same line
  $line =~ s/(?:\s*X<[^>]*>)+\s*$//;
  # Strip POD formatting from the name (5.34+: C<...>, C<< ... >>, etc.)
  if ($line =~ /^[CIB]<<\s*(.*?)\s*>>$/) {
    $line = $1;
  }
  elsif ($line =~ /^[CIB]<(.*)>$/) {
    $line = $1;
  }
  $line =~ s/^\s+//;
  $line =~ s/\s+$//;
  return length($line) ? $line : undef;
}

sub _flush_entries {
  my ($pending_names, $text_ref, $section, $entries) = @_;
  return unless @$pending_names;

  my $text = defined $$text_ref ? $$text_ref : '';
  # Strip leading X<...> index-only lines
  $text =~ s/\A(?:\s*(?:X<[^>]*>)+\s*\r?\n)+//;
  $text =~ s/\s+\z//;
  $text =~ s/\A\s+//;

  foreach my $name (@$pending_names) {
    if (exists $entries->{$name}) {
      my $prev = $entries->{$name}{text};
      if (length($text) && $prev ne $text) {
        $entries->{$name}{text} = length($prev) ? "$prev\n\n$text" : $text;
      }
    }
    else {
      my %entry = (
        name => $name,
        text => $text,
      );
      $entry{section} = $section if defined $section && length $section;
      $entries->{$name} = \%entry;
    }
  }

  @$pending_names = ();
  $$text_ref = '';
  return;
}

sub _get_entries {
  my $output = shift;
  my $entries = {};
  my @pending_names;
  my $cur_text = '';
  my $cur_section;
  my $in_ignored_section = 0;
  my $over_depth = 0;
  my $in_entry = 0;

  foreach my $node (@$output) {
    my $type = $node->{type};
    next if $type eq 'nonpod';

    if ($type eq 'command') {
      my $command = $node->{command};

      if ($command eq 'head1') {
        _flush_entries(\@pending_names, \$cur_text, $cur_section, $entries)
          if $in_entry;
        $in_entry = 0;
        $over_depth = 0;
        my $sec = $node->{content};
        $sec =~ s/^\s+//;
        $sec =~ s/\s+$//;
        $in_ignored_section = ($sec =~ /^Undocumented\b/i) ? 1 : 0;
        $cur_section = ($in_ignored_section || $NON_API_SECTIONS{$sec}) ? undef : $sec;
        next;
      }

      if ($command eq 'over') {
        $over_depth++;
        next;
      }

      if ($command eq 'back') {
        if ($over_depth > 0) {
          $over_depth--;
        }
        if ($in_entry && $over_depth == 0) {
          _flush_entries(\@pending_names, \$cur_text, $cur_section, $entries);
          $in_entry = 0;
        }
        if (defined $node->{content} && $node->{content} =~ /^=head1\s+([^\r\n]+)/m) {
          my $sec = $1;
          $sec =~ s/^\s+//;
          $sec =~ s/\s+$//;
          $in_ignored_section = ($sec =~ /^Undocumented\b/i) ? 1 : 0;
          $cur_section = ($in_ignored_section || $NON_API_SECTIONS{$sec}) ? undef : $sec;
        }
        next;
      }

      if ($command eq 'item') {
        next if $in_ignored_section;
        if ($over_depth <= 1) {
          my $raw = defined $node->{content} ? $node->{content} : '';
          # Skip table-of-contents items (5.34+: =item L</Section>)
          next if $raw =~ /^\s*L</;

          my $name = _extract_item_name($raw);
          next unless defined $name;

          if ($in_entry && $cur_text =~ /\S/) {
            _flush_entries(\@pending_names, \$cur_text, $cur_section, $entries);
          }
          push @pending_names, $name;
          $in_entry = 1;
        }
        elsif ($in_entry) {
          # Nested =item (e.g. flag bullet lists inside an API entry)
          $cur_text .= $node->{content};
        }
        next;
      }

      # Any other command (=for, =encoding, =head2, etc.)
      if ($in_entry && $over_depth == 0) {
        _flush_entries(\@pending_names, \$cur_text, $cur_section, $entries);
        $in_entry = 0;
      }
    }
    elsif ($in_entry && ($type eq 'text' || $type eq 'blank')) {
      my $content = $node->{content};
      # Skip standalone X<...> index lines before body text starts
      if ($cur_text !~ /\S/ && $content =~ /^\s*(?:X<[^>]*>)+\s*$/) {
        next;
      }
      $cur_text .= $content;
    }
  }

  _flush_entries(\@pending_names, \$cur_text, $cur_section, $entries)
    if $in_entry;

  return $entries;
}

sub write_data_store {
  shift if @_ and defined $_[0] and $_[0] eq __PACKAGE__;
  my ($indices_by_ver, $out_file) = @_;
  croak("Need indices_by_ver hashref")
    unless ref($indices_by_ver) eq 'HASH' && %$indices_by_ver;
  croak("Need output file path")
    unless defined $out_file && length $out_file;

  require Sereal::Encoder;

  my @vers = sort keys %$indices_by_ver;
  my $newest_ver = $vers[-1];

  my (@sections, %sec_id);
  foreach my $ver (@vers) {
    my $idx = $indices_by_ver->{$ver};
    foreach my $name (sort keys %$idx) {
      my $sec = $idx->{$name}{section};
      next unless defined $sec && length $sec;
      if (!exists $sec_id{$sec}) {
        croak("Too many unique sections (>= 255) for packed format")
          if @sections >= 254;
        $sec_id{$sec} = scalar @sections;
        push @sections, $sec;
      }
    }
  }

  my %pool_id;
  my (@f1_pool, %f1_set);
  my $newest_idx = $indices_by_ver->{$newest_ver};
  foreach my $name (sort keys %$newest_idx) {
    my $entry = $newest_idx->{$name};
    my $text = defined $entry->{text} ? $entry->{text} : '';
    my $tid = $pool_id{$text};
    if (!defined $tid) {
      $tid = scalar @f1_pool;
      $pool_id{$text} = $tid;
      push @f1_pool, $text;
    }
    my $sid_plus1 = (defined $entry->{section} && length $entry->{section})
      ? ($sec_id{ $entry->{section} } + 1)
      : 0;
    $f1_set{$name} = ($tid << 8) | $sid_plus1;
  }

  my $f1_n = scalar @f1_pool;
  my (@f2_pool, %f2_vers, @newest_aliases);
  my $prev_ver = $newest_ver;
  my $prev_map = \%f1_set;

  foreach my $ver (reverse @vers[0 .. $#vers - 1]) {
    my $idx = $indices_by_ver->{$ver};
    my %cur_map;
    foreach my $name (sort keys %$idx) {
      my $entry = $idx->{$name};
      my $text = defined $entry->{text} ? $entry->{text} : '';
      my $tid = $pool_id{$text};
      if (!defined $tid) {
        $tid = $f1_n + scalar @f2_pool;
        $pool_id{$text} = $tid;
        push @f2_pool, $text;
      }
      my $sid_plus1 = (defined $entry->{section} && length $entry->{section})
        ? ($sec_id{ $entry->{section} } + 1)
        : 0;
      $cur_map{$name} = ($tid << 8) | $sid_plus1;
    }

    my (%set, @del);
    foreach my $name (sort keys %cur_map) {
      if (!exists $prev_map->{$name} || $cur_map{$name} != $prev_map->{$name}) {
        $set{$name} = $cur_map{$name};
      }
    }
    foreach my $name (sort keys %$prev_map) {
      push @del, $name unless exists $cur_map{$name};
    }

    if (!%set && !@del) {
      if ($prev_ver eq $newest_ver) {
        push @newest_aliases, $ver;
      }
      else {
        $f2_vers{$ver} = { alias => $prev_ver };
      }
    }
    else {
      $f2_vers{$ver} = { base => $prev_ver, set => \%set, del => \@del };
      $prev_ver = $ver;
      $prev_map = \%cur_map;
    }
  }

  my $enc = Sereal::Encoder->new({
    protocol_version   => 4,
    compress           => Sereal::Encoder::SRL_ZSTD(),
    compress_level     => 22,
    compress_threshold => 1,
    dedupe_strings     => 1,
    sort_keys          => 1,
  });

  my $frame1 = $enc->encode({
    format   => 2,
    newest   => $newest_ver,
    aliases  => \@newest_aliases,
    sections => \@sections,
    pool     => \@f1_pool,
    set      => \%f1_set,
  });

  my $frame2 = $enc->encode({
    pool     => \@f2_pool,
    versions => \%f2_vers,
  });

  open my $fh, '>', $out_file or die "Cannot write '$out_file': $!";
  binmode $fh;
  print {$fh} <<'END_PM';
package Perl::APIReference::Data;
use 5.006;
use strict;
use warnings;
use Carp qw(croak);
use Sereal::Decoder ();

our $VERSION = '0.26';

my ($F1, $F2, $DATA_START, $F1_LEN, $F2_LEN);

sub clear_cache {
  $F1 = undef;
  $F2 = undef;
  return;
}

sub is_history_loaded {
  return defined $F2 ? 1 : 0;
}

sub _init_header {
  return if defined $DATA_START;
  binmode(*DATA);
  $DATA_START = tell(*DATA);
  my $hdr = '';
  read(*DATA, $hdr, 8) == 8 or croak("Corrupt DATA header in " . __PACKAGE__);
  ($F1_LEN, $F2_LEN) = unpack('NN', $hdr);
  seek(*DATA, $DATA_START, 0);
  return;
}

sub _read_frame {
  my ($offset, $len) = @_;
  _init_header();
  seek(*DATA, $DATA_START + 8 + $offset, 0);
  my $buf = '';
  my $got = read(*DATA, $buf, $len);
  seek(*DATA, $DATA_START, 0);
  croak("Truncated DATA frame in " . __PACKAGE__) unless defined $got && $got == $len;
  return Sereal::Decoder::decode_sereal($buf);
}

sub _load_frame1 {
  return $F1 if defined $F1;
  _init_header();
  $F1 = _read_frame(0, $F1_LEN);
  return $F1;
}

sub _load_frame2 {
  return $F2 if defined $F2;
  _load_frame1() unless defined $F1;
  _init_header();
  $F2 = _read_frame($F1_LEN, $F2_LEN);
  return $F2;
}

sub index_for_version {
  my ($ver) = @_;
  croak("Need perl version") unless defined $ver;

  my $f1       = _load_frame1();
  my $f1_pool  = $f1->{pool};
  my $sections = $f1->{sections};
  my $newest   = $f1->{newest};

  my $is_newest = ($ver eq $newest);
  if (!$is_newest) {
    foreach my $a (@{ $f1->{aliases} }) {
      if ($ver eq $a) {
        $is_newest = 1;
        last;
      }
    }
  }

  if ($is_newest) {
    my $set = $f1->{set};
    my %index;
    while (my ($name, $packed) = each %$set) {
      my $tid = $packed >> 8;
      my $sid = $packed & 0xff;
      my %entry = (
        name => $name,
        text => $f1_pool->[$tid],
      );
      $entry{section} = $sections->[$sid - 1] if $sid;
      $index{$name} = \%entry;
    }
    return \%index;
  }

  my $f2       = _load_frame2();
  my $f2_pool  = $f2->{pool};
  my $versions = $f2->{versions};
  my $f1_n     = scalar @$f1_pool;

  my $cur = $ver;
  my %seen;
  while ($cur ne $newest && exists $versions->{$cur} && exists $versions->{$cur}{alias}) {
    croak("Alias cycle for version '$ver'") if $seen{$cur}++;
    $cur = $versions->{$cur}{alias};
  }
  croak("Unknown perl version '$ver' in data store")
    unless $cur eq $newest || exists $versions->{$cur};

  my @chain;
  while (defined $cur && $cur ne $newest) {
    my $node = $versions->{$cur};
    croak("Missing base version '$cur'") unless $node;
    push @chain, $node;
    $cur = $node->{base};
  }

  my %raw = %{ $f1->{set} };
  foreach my $node (reverse @chain) {
    if (my $del = $node->{del}) {
      delete @raw{@$del} if @$del;
    }
    if (my $set = $node->{set}) {
      @raw{keys %$set} = values %$set;
    }
  }

  my %index;
  while (my ($name, $packed) = each %raw) {
    my $tid = $packed >> 8;
    my $sid = $packed & 0xff;
    my %entry = (
      name => $name,
      text => $tid < $f1_n ? $f1_pool->[$tid] : $f2_pool->[$tid - $f1_n],
    );
    $entry{section} = $sections->[$sid - 1] if $sid;
    $index{$name} = \%entry;
  }
  return \%index;
}

1;
__DATA__
END_PM
  print {$fh} pack('NN', length($frame1), length($frame2)), $frame1, $frame2;
  close $fh or die "Cannot close '$out_file': $!";
  return;
}

sub write_version_shim {
  shift if @_ and defined $_[0] and $_[0] eq __PACKAGE__;
  my ($ver, $out_dir) = @_;
  croak("Need canonical version string like 5.040002")
    unless defined $ver && $ver =~ /^5\.(\d{3})(\d{3})$/;
  my ($maj, $min) = ($1, $2);
  my $classname = "Perl::APIReference::V5_${maj}_${min}";
  require File::Spec;
  my $out_file = File::Spec->catfile($out_dir, "V5_${maj}_${min}.pm");

  open my $fh, '>', $out_file or die "Cannot write '$out_file': $!";
  print {$fh} <<"END_SHIM";
package $classname;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my \$class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('$ver'),
    perl_version => '$ver',
  } => \$class);
}

1;
END_SHIM
  close $fh or die "Cannot close '$out_file': $!";
  return $out_file;
}

1;
__END__

=head1 NAME

Perl::APIReference::Generator - Generate an APIReference from a perlapi.pod

=head1 SYNOPSIS

  use Perl::APIReference::Generator;
  my $api = Perl::APIReference::Generator->parse(
    file => 'perlapi.5.10.0.pod',
    perl_version => '5.10.0',
  );
  # $api is now a Perl::APIReference object

=head1 DESCRIPTION

Generate a perl API reference object from a F<perlapi.pod> file.
This is a maintainer's tool and requires L<Pod::Eventual::Simple>.

=head1 SEE ALSO

L<Perl::APIReference>

L<perlapi>

=head1 AUTHOR

Steffen Mueller, E<lt>smueller@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2009-2026 by Steffen Mueller

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.6.0 or,
at your option, any later version of Perl 5 you may have available.

=cut
