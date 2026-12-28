package Price;
use v5.38;

sub shipping ($total, $is_member) {
    return 0 if $is_member && $total >= 5000;
    return 500;
}

1;
