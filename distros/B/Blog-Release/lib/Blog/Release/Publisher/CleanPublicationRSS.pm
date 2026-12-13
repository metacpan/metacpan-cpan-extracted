package Blog::Release::Publisher::CleanPublicationRSS;
our $VERSION = '0.001';
# ABSTRACT: Keep RSS publication dates stable across rebuilds

use Object::Pad;
use XML::LibXML;
use File::Copy qw(copy);
use File::Spec::Functions qw(catfile);
use DateTime::Format::Mail;
use Blog::Release::Git qw(add commit);

class Blog::Release::Publisher::CleanPublicationRSS {
  field $builddir :param;
  field $refresh_date :param = undef;
  field $baseline_file :param = 'index-publication-dates.xml';

  method _format_mail_time($date) {
    return DateTime::Format::Mail->parse_datetime($date);
  }

  method fix_dates() {
    my $source_rss = catfile($builddir, 'index.xml');
    my $fixed_rss  = catfile($builddir, 'index-publication-dates.xml');

    if (!-f $baseline_file) {
      copy($source_rss, $fixed_rss);
      $self->update_baseline();
      return;
    }

    my %old_dates;
    my $old_xml = XML::LibXML->load_xml(location => $baseline_file);
    foreach my $item ($old_xml->findnodes('//item')) {
      my $link = $item->findvalue('link');
      my $date = $item->findvalue('pubDate');
      $old_dates{$link} = $date;
    }

    my $new_xml = XML::LibXML->load_xml(location => $source_rss);
    foreach my $item ($new_xml->findnodes('//item')) {
      my $link = $item->findvalue('link');
      my ($date_node) = $item->findnodes('pubDate');

      if (my $old_date = $old_dates{$link}) {
        if ($refresh_date) {
          my $pub_dt = $self->_format_mail_time($old_date);
          next if $pub_dt < $refresh_date;
        }

        $date_node->removeChildNodes();
        $date_node->appendText($old_date);
      }
    }

    my @items = $new_xml->findnodes('//item');

    my @sorted = sort {
      my $date_a = $self->_format_mail_time($a->findvalue('pubDate'));
      my $date_b = $self->_format_mail_time($b->findvalue('pubDate'));

      my $date_cmp = $date_b <=> $date_a;

      return $date_cmp if $date_cmp != 0;
      return $a->findvalue('title') cmp $b->findvalue('title');
    } @items;

    my ($channel) = $new_xml->findnodes('//channel');
    foreach my $item (@items) {
      $item->unbindNode();
    }
    for my $node ($channel->childNodes) {
      $node->unbindNode if $node->nodeType == XML_TEXT_NODE;
    }
    foreach my $item (@sorted) {
      $channel->appendChild($item);
    }

    $new_xml->toFile($fixed_rss);
  }

  method update_baseline() {
    my $fixed_rss = catfile($builddir, 'index-publication-dates.xml');
    copy($fixed_rss, $baseline_file);
    add($baseline_file);
    commit("Update RSS publication dates");
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Publisher::CleanPublicationRSS - Keep RSS publication dates stable across rebuilds

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
