package PDL::ML::Gateway::Router::Heuristic;

use 5.016;
use strict;
use warnings;

our $VERSION = '0.016';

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
