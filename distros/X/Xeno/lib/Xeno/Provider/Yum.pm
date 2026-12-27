use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Yum v0.0.3 : isa(Xeno::Provider::Dnf) {
    use Xeno::Provider;
    use Xeno::Provider::Dnf;
    #
    method id () {'yum'}

    method dnf_bin () {
        return $self->bin_path if defined $self->bin_path && $self->bin_path ne '';
        return $self->find_bin('yum') // $self->find_bin('dnf');
    }
};
#
1;
