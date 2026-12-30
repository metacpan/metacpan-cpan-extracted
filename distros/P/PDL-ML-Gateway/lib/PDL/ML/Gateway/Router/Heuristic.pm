package PDL::ML::Gateway::Router::Heuristic;

use 5.016;
use strict;
use warnings;

our $VERSION = '0.017';

sub new {
    my ($class, %args) = @_;
    return bless {
        default_route => $args{default_route} // 'general',
        rules         => $args{rules} // [
            { route => 'code', pattern => qr/(?:\b(?:perl|python|rust|sql|regex|refactor|debug|function|subroutine|compile)\b|(?<!\w)c\+\+(?!\w))/i },
            { route => 'math', pattern => qr/\b(?:integral|derivative|matrix|eigenvalue|theorem|proof|equation)\b/i },
        ],
    }, $class;
}

sub route {
    my ($self, $prompt) = @_;
    $prompt //= '';
    for my $rule (@{ $self->{rules} }) {
        if ($prompt =~ $rule->{pattern}) {
            return ($rule->{route}, 'heuristic:' . $rule->{route});
        }
    }
    return ($self->{default_route}, 'default');
}

1;

__END__

=head1 NAME

PDL::ML::Gateway::Router::Heuristic - Choose a route by matching words in a prompt

=head1 DESCRIPTION

This is the default router for the virtual models of L<PDL::ML::Gateway>. It
tests a prompt against a list of patterns and returns the name of a route.

=head1 METHODS

=head2 new

=for ref

Create a router.

=for usage

    my $router = PDL::ML::Gateway::Router::Heuristic->new(
      default_route => 'general',
      rules         => [ { route => 'sql', pattern => qr/\bselect\b/i } ],
    );

Both options are optional. C<default_route> is C<general> by default. C<rules>
replaces the built-in rules, which give C<code> for words such as C<python>,
C<debug>, and C<function>, and C<math> for words such as C<matrix> and
C<theorem>. The built-in rules ignore case.

=head2 route

=for ref

Return the route for a prompt, and the reason for it.

=for usage

    my ($route, $reason) = $router->route($prompt);

The first rule that matches wins, and the reason is C<heuristic:> and the route
name. If none matches, returns the default route and the reason C<default>. An
undefined prompt counts as an empty string.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
