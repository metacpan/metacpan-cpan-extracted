package Price;
use v5.38;

sub shipping ($total) {
    return $total >= 5000 ? 0 : 500;
}

1;
