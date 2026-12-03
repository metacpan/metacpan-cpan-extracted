// Copyright 2026 davenonymous
// SPDX-License-Identifier: MIT
#pragma once

#include <stdexcept>
#include <string>

namespace tfnet {

// What went wrong with a connection, for callers that branch on it (the C
// API maps it to its error codes).
enum class ErrorKind {
	Network,  // the address does not resolve, or the socket fails
	Timeout,  // the server did not answer in time
	Rejected,  // the server refused the connection, with its reason
	State,  // a call that does not fit the connection's state, such as a user command of a spectator
	Argument,  // an option or argument that cannot be used
};

// Every failure of libtfnet that is not a tfdemo::ParseError (broken data
// from the server) is an Error.
class Error : public std::runtime_error {
public:
	Error(ErrorKind kind, const std::string &message) : std::runtime_error(message), kind_(kind) {}

	ErrorKind kind() const noexcept { return kind_; }

private:
	ErrorKind kind_;
};

[[noreturn]] inline void fail(ErrorKind kind, const std::string &message) { throw Error(kind, message); }

}  // namespace tfnet
