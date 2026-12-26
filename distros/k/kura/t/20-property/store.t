use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';

use v5.36;
use lib './t/lib';

use Exporter ();
use Test2::Tools::FastCheck;
use MyConstraint;

use kura ();

my $package = 'TestStore00';

sub variable ($package, $name) {
    no strict 'refs';
    return \@{"${package}::$name"};
}

property 'constraints are stored as is, and listed in the order of declaration' => [
    fc->unique_array(fc->tuple(fc->constant_from('', '_'), fc->nat), selector => sub ($id) { "@$id" }),
], sub ($ids) {
    $package++;

    my @public;
    for my $id (@$ids) {
        my ($prefix, $number) = @$id;
        my $name       = "${prefix}Item$number";
        my $constraint = MyConstraint->new;

        kura->import_into($package, $name => $constraint);
        ref_is $package->can($name)->(), $constraint;
        push @public, $name unless $prefix;

        like dies { kura->import_into($package, $name => MyConstraint->new) }, qr/^'$name' is already defined/;
        ref_is $package->can($name)->(), $constraint, 'not replaced';
    }

    is variable($package, $_), \@public for qw(KURA EXPORT_OK);
};

property 'nothing is stored when the declaration is invalid' => [
    fc->constant_from(undef, 'BEGIN', 'ENV', 'Item'),
    fc->oneof(fc->constant_from(undef, 0, ''), fc->integer, fc->string, fc->array(fc->integer)),
], sub ($name, $constraint) {
    $package++;

    my $reason = !defined $name      ? 'name is required'
               : $name ne 'Item'     ? "'$name' is forbidden"
               : defined $constraint ? 'Invalid constraint'
               :                       'constraint is required';

    like dies { kura->import_into($package, $name => $constraint) }, qr/^\Q$reason\E/;
    is variable($package, $_), [] for qw(KURA EXPORT_OK);
    ok !$package->can($name) if defined $name;
};

done_testing;
