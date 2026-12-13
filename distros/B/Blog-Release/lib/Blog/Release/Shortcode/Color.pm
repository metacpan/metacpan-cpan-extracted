package Blog::Release::Shortcode::Color;
our $VERSION = '0.001';
# ABSTRACT: Strip the Hugo color shortcode

use Object::Pad;

class Blog::Release::Shortcode::Color {
  method process($line) {
    # {{< color "#ff0000" >}} -> keep color value
    $line =~ s/\{\{<\s*color\s+"?([^">]+)"?\s*>\}\}/$1/g;
    return $line;
  }
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Shortcode::Color - Strip the Hugo color shortcode

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
