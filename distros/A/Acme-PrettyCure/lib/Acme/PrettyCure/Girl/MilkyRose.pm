# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use experimental qw(class builtin);

class Acme::PrettyCure::Girl::MilkyRose :isa(Acme::PrettyCure::Girl);

# She is also the fairy Milk: she turns back into the fairy with powerdown.
field $is_fairy :param = false;

ADJUST {
    $is_fairy = Acme::PrettyCure::Girl::to_boolean($is_fairy);
}

method is_fairy (@value) {
    $is_fairy = Acme::PrettyCure::Girl::to_boolean($value[0]) if @value;
    return $is_fairy;
}

method name { $is_fairy ? $self->fairy_name : $self->SUPER::name }

method powerdown {
    $self->is_precure(false);
    $is_fairy = true;
}

method transform (@buddies) {
    $is_fairy = false;
    return $self->SUPER::transform(@buddies);
}
