package Price;
use v5.38;

sub discounted ($price, $member, $coupon) {
    # Members, and big orders with a coupon
    if ($member || $coupon && $price >= 5000) { return $price * 0.9 }
    return $price;
}

1;
