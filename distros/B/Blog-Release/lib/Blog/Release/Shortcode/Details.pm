package Blog::Release::Shortcode::Details;
our $VERSION = '0.001';
# ABSTRACT: Strip the Hugo details shortcode

use Object::Pad;

class Blog::Release::Shortcode::Details {
  method process($line) {
    $line =~ s/\{\{<\s*details.*\"(.+)\"?>\}\}/$1/g;
    $line =~ s/\{\{<\s*\/details\s*>\}\}//g;
    return $line;
  }
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Shortcode::Details - Strip the Hugo details shortcode

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
