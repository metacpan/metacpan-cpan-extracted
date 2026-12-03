#!/usr/bin/env perl

use strict;
use warnings;

use Test::More ('tests' => 29);

{
	package IONE;

	eval 'use fields::guarded qw(field1);';

	::like($@, qr/^Odd number of elements in import arguments/, 'fail when module is used with argument not looking like a hash');
}

{
	package INHOA;

	eval 'use fields::guarded ("field1" => "get", "field2" => "get");';

	::like($@, qr/^Values of import arguments hash must be array refs/, 'fail when module argument is not a hash of array refs');
}

{
	package IUFP;

	eval 'use fields::guarded ("field1" => ["has"]);';

	::like($@, qr/^Unknown field property 'has'/, 'fail when module is used with unknown properties for fields');
}

{
	package IVNF;

	use fields::guarded;
}

{
	package IVGP;

	use fields::guarded (
		'field1' => [ 'get' ]
	);

	sub new {
		my ($class, $value1) = @_;

		my IVGP $self = fields::guarded::new($class);

		$self->{'field1'} = $value1;

		return $self;
	}
}

{
	package IVP;

	use base qw(IVGP);

	sub get_field1_as_string {
		my IVP $self = shift();

		return '' . $self->{'field1'};
	}
}

{
	package IVC;

	use base qw(IVP);

	use fields::guarded (
		'field2' => [ 'get', 'set' ]
	);

	sub new {
		my ($class, $value1, $value2) = @_;

		my IVC $self = fields::guarded::new($class);

		$self->SUPER::new($value1);
		$self->{'field2'} = $value2;

		return $self;
	}
}

{
	package IVGC;

	use base qw(IVC);

	use fields::guarded (
		'field3' => [ 'is', 'set' ]
	);

	sub new {
		my ($class, $value1, $value2, $value3) = @_;

		my IVGC $self = fields::guarded::new($class);

		$self->SUPER::new($value1, $value2);
		$self->{'field3'} = $value3;

		return $self;
	}
}

ok(defined(IVNF->can('VALIDATE_ACCESS')), 'validator sub defined in IVNF');
ok(defined(IVGP->can('VALIDATE_ACCESS')), 'validator sub defined in IVGP');
ok(defined(IVP->can('VALIDATE_ACCESS')), 'validator sub defined in IVP');
ok(defined(IVC->can('VALIDATE_ACCESS')), 'validator sub defined in IVC');
ok(defined(IVGC->can('VALIDATE_ACCESS')), 'validator sub defined in IVGC');

my IVGP $ivgp = IVGP->new('val1');

ok(defined($ivgp->can('get_field1')), 'getter for field1 defined for IVGP instance');
is($ivgp->get_field1(), 'val1', 'getter for field1 return value for IVGP instance');

my IVP $ivp = IVP->new('val2');

ok(defined($ivp->can('get_field1')), 'getter for field1 defined for IVP instance');
is($ivp->get_field1(), 'val2', 'getter for field1 return value for IVP instance');
is($ivp->get_field1_as_string(), 'val2', 'alternative getter for field1 return value for IVP instance');

my IVC $ivc = IVC->new('val3', 'val4');

ok(defined($ivc->can('get_field1')), 'getter for field1 defined for IVC instance');
ok(defined($ivc->can('get_field2')), 'getter for field2 defined for IVC instance');
ok(defined($ivc->can('set_field2')), 'setter for field2 defined for IVC instance');
is($ivc->get_field1(), 'val3', 'getter for field1 return value for IVC instance');
is($ivc->get_field2(), 'val4', 'getter for field2 return value for IVC instance');

$ivc->set_field2('val5');

is($ivc->get_field2(), 'val5', 'getter for field2 return value after setter for IVC instance');

my IVGC $ivgc = IVGC->new('val6', 'val7', 'val8');

ok(defined($ivgc->can('get_field1')), 'getter for field1 defined for IVGC instance');
ok(defined($ivgc->can('get_field2')), 'getter for field2 defined for IVGC instance');
ok(defined($ivgc->can('set_field2')), 'setter for field2 defined for IVGC instance');
ok(defined($ivgc->can('is_field3')), 'getter for field3 defined for IVGC instance');
ok(defined($ivgc->can('set_field3')), 'setter for field3 defined for IVGC instance');
is($ivgc->get_field1(), 'val6', 'getter for field1 return value for IVGC instance');
is($ivgc->get_field2(), 'val7', 'getter for field2 return value for IVGC instance');
is($ivgc->is_field3(), 'val8', 'getter for field3 return value for IVGC instance');

$ivgc->set_field2('val9');
$ivgc->set_field3('val10');

is($ivgc->get_field2(), 'val9', 'getter for field2 return value after setter for IVC instance');
is($ivgc->is_field3(), 'val10', 'getter for field3 return value after setter for IVC instance');
