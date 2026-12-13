package Blog::Release::Shortcode::Links;
our $VERSION = '0.001';
# ABSTRACT: Strip the Hugo link shortcodes

use Object::Pad;

class Blog::Release::Shortcode::Links {
  method process($line) {
    # {{< link-metacpan "Module::Name" >}}text{{< /link-metacpan >}}
    # Keep the text between tags
    $line =~ s/\{\{<\s*link(?:-\w+)?\s+.*?>\}\}//g;
    $line =~ s/\{\{<\s*\/link(?:-\w+)?\s*>\}\}//g;
    return $line;
  }
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Shortcode::Links - Strip the Hugo link shortcodes

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
