#!/usr/bin/env perl

use strict;
use warnings;

use Test::More ('tests' => 3);

{
	package CNCN;

	use fields::guarded;

	sub new {
		return fields::guarded::new();
	}
}

{
	package CCNIH;

	use fields::guarded;

	sub new {
		return fields::guarded::new(bless({}, 'Foo'));
	}
}

{
	package CNPI;

	use fields::guarded (); # importing with an epmty list skips the import subroutine

	sub new {
		my ($class) = @_;
		return fields::guarded::new($class);
	}
}

eval 'CNCN->new()';

like($@, qr/Field-based object constructor called without a class name/, 'fail when constructor called without class name');

eval 'CCNIH->new()';

like($@, qr/Field-based object constructor called with a blessed ref that is not an instance of a subclass of the calling class/, 'fail when constructor called with a blessed ref that is not an instance of a subclass of the calling package');

eval 'CNPI->new()';

like($@, qr/Field-based object constructor called without import of the pragma in the class hierarchy/, 'fail when constructor called without import in hierarchy');
