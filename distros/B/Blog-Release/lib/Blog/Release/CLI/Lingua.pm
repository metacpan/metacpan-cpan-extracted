package Blog::Release::CLI::Lingua;
our $VERSION = '0.001';
# ABSTRACT: Generate tags and keywords for posts

use Moo;
use utf8;
use v5.40;

use File::Spec::Functions qw(catfile);
use Blog::Release::Post;
use Blog::Release::Post::Lingua;

with qw(
  YA::CLI::ActionRole
  Blog::Release::CLI::Role::Base
);

sub action { 'lingua' }
sub usage_pod { 1 }

sub cli_options {
  return ('config=s', 'force|f', 'all', 'fk|force-keyword|force-keywords', 'ft|force-tag|force-tags', 'queue');
}

sub run {
  my $self = shift;

  my @posts
    = $self->_cli_args->{all}
    ? $self->_get_all_posts()
    : $self->_get_posts_from_args();

  foreach my $post (@posts) {
    my $nlp = Blog::Release::Post::Lingua->new(
      config => $self->config,
      content => $post->content,
      corpus => [ $self->_get_all_posts() ],
    );

    my $tags     = $nlp->tags;
    my $keywords = $nlp->keywords;

    my $updated = 0;
    if (!@{$post->tags} || $self->_cli_args->{force} || $self->_cli_args->{ft}) {
      $post->set(tags => $tags);
      $updated ||= 1;
    }
    elsif (@{$post->tags} < 10) {
      my @tags = @{$post->tags};
      my %hash = map { $_ => 1 } @tags;
      while (@tags < 10) {
        my $t = shift @$tags;
        push(@tags, $t) unless exists $hash{$t};
      }
      if (@tags > @{$post->tags}) {
        $post->set(tags => \@tags);
        $updated ||= 1;
      }
    }

    if (!@{$post->keywords} || $self->_cli_args->{force} || $self->_cli_args->{fk}) {
      $post->set(keywords => $keywords);
      $updated ||= 1;
    }
    elsif (@{$post->keywords} < 20) {
      my @keywords = @{$post->keywords};
      my %hash = map { $_ => 1 } @keywords;
      while (@keywords < 20) {
        my $kw = shift @$keywords;
        unless (defined $kw) {
          last;
        }
        push(@keywords, $kw) unless exists $hash{$kw};
      }
      if (@keywords > @{$post->keywords}) {
        $post->set(keywords => \@keywords);
        $updated ||= 1;
      }
    }

    $post->save() if $updated;
  }

}

sub _load_plugins {
  my $self = shift;

  my $plugin_names = $self->config->config->{lingua}{plugins} // [];

  my @plugins;
  foreach my $class (@$plugin_names) {
    eval "require $class" or die "Cannot load plugin $class: $@";
    push @plugins, $class->new();
  }

  return @plugins;
}

sub _get_all_posts {
  my $self = shift;

  my @posts;
  my $types = $self->config->types;

  foreach my $type_name (@$types) {
    my $type_config = $self->config->type_config($type_name);
    my $content_dir = catfile('content', $type_config->{path});

    next unless -d $content_dir;

    opendir my $dh, $content_dir or next;

    while (my $item = readdir($dh)) {
      next if $item =~ /^\./;
      next if $item =~ /^_index.md/;

      my $full_path = catfile($content_dir, $item);

      # Regular .md file
      if ($item =~ /\.md$/ && -f $full_path) {
        push @posts,
          Blog::Release::Post->new(
          file   => $full_path,
          config => $self->config
          );
      }

      # Bundle
      elsif (-d $full_path && -f catfile($full_path, 'index.md')) {
        push @posts,
          Blog::Release::Post->new(
          file   => catfile($full_path, 'index.md'),
          config => $self->config
          );
      }
    }

    closedir($dh);
  }

  return @posts;
}

sub _get_posts_from_args {
  my $self = shift;

  my @posts;
  foreach my $file (@ARGV) {
    push @posts,
      Blog::Release::Post->new(
      file   => $file,
      config => $self->config
      );
  }

  if (!@posts) {
    die "No posts given on the command line\n";
  }

  return @posts;
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Lingua - Generate tags and keywords for posts

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
