package Blog::Release::Post::Lingua;
our $VERSION = '0.001';
# ABSTRACT: Extract tags and keywords from post content

use Object::Pad;
use Lingua::StopWords qw(getStopWords);
use Lingua::EN::Tagger;
use Lingua::TermWeight;
use Lingua::TermWeight::WordSegmenter::SplitBySpace;
use Carp qw(croak cluck);

class Blog::Release::Post::Lingua {
  field $content :param;
  field $corpus  :param = [];
  field $plugins :param = [];
  field $clean_content;
  field $tags;
  field $keywords;
  field $config :param;

  ADJUST {
    $clean_content = $self->_clean($content);
    $self->_extract();
  }

  method _clean($text) {
    if (!$text) {
      cluck("No text given");
    }
    my @lines = split /\n/, $text;
    my @clean_lines;
    my $in_code_block = 0;

    foreach my $line (@lines) {
      # Toggle code block state
      if ($line =~ /^```/) {
        $in_code_block = !$in_code_block;
        next;
      }

      next if $in_code_block;

      # Apply plugins
      foreach my $plugin (@$plugins) {
        $line = $plugin->process($line);
      }

      # Standard cleanup
      $line =~ s/`//g;            # Backticks
      $line =~ s/<[^>]+>//g;      # HTML tags
      $line =~ s/\w+?:\/\/\S+//g; # URLs

      push @clean_lines, $line;
    }

    return join("\n", @clean_lines);
  }



  method _extract() {
    my $stopwords = getStopWords('en');
    foreach (@{$config->lingua->{stopwords}}) {
      $stopwords->{$_} = 1;
    }

    my $tfidf = Lingua::TermWeight->new(
      word_segmenter => Lingua::TermWeight::WordSegmenter::SplitBySpace->new
    );

    # Build corpus - all documents at once
    my @all_docs = map { $self->_clean($_->content) } grep { defined $_->content } @$corpus;
    push @all_docs, $clean_content;  # Add current doc

    # Calculate TF-IDF for all documents
    my $tf_idfs = $tfidf->tf_idf(documents => \@all_docs);

    # Get scores for the current document (last one)
    my $current_doc_index = $#all_docs;
    my $scores = $tf_idfs->[$current_doc_index];
    # Split multi-word terms and re-score
    my %word_scores;
    foreach my $term (keys %$scores) {
      my @words = split(/\W+/, lc($term));
      foreach my $word (@words) {
        next if length($word) < 3 || $stopwords->{$word};
        $word_scores{$word} += $scores->{$term};  # Accumulate scores
      }
    }

    # Sort by score
    my @ranked = sort { $word_scores{$b} <=> $word_scores{$a} } keys %word_scores;

    $tags = [ grep { defined } @ranked[0..9] ];
    $keywords = [ grep { defined } @ranked[0..19] ];
  }

  method tags() {
    return $tags;
  }

  method keywords() {
    return $keywords;
  }

  method content() {
    return $clean_content;
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Post::Lingua - Extract tags and keywords from post content

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
