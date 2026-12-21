// Copyright (c) 2026 Yuki Kimoto
// MIT License

#include "spvm_native.h"
#include "uv.h"
#include "spvm_uv.h"

static const char* FILE_NAME = "UV/Handle/UDP.c";

void SPVM__UV__Handle__UDP__alloc_cb(uv_handle_t* uv_handle, size_t suggested_size, uv_buf_t* uv_buf) {
  
  int32_t error_id = 0;
  
  SPVM__UV__Handle__HANDLE_DATA* uv_handle_data = (SPVM__UV__Handle__HANDLE_DATA*)uv_handle->data;
  
  SPVM_ENV* env = uv_handle_data->env;
  SPVM_VALUE* stack = env->new_stack(env);
  
  int32_t scope_id = env->enter_scope(env, stack);
  
  uv_buf->base = NULL;
  uv_buf->len = 0;
  
  SPVM_OBJ* obj_uv_handle = uv_handle_data->obj_uv_handle;
  
  SPVM_OBJ* obj_buffer = env->get_field_object_by_name(env, stack, obj_uv_handle, "recv_buffer", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in SPVM__UV__Handle__UDP__alloc_cb]\nGetting UV::Handle::UDP#recv_buffer field failed.");
    goto END_OF_FUNC;
  }
  
  if (!obj_buffer) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in SPVM__UV__Handle__UDP__alloc_cb]\n`recv_buffer` is NULL.");
    goto END_OF_FUNC;
  }
  
  int32_t buffer_length = env->get_field_int_by_name(env, stack, obj_uv_handle, "recv_buffer_length", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in SPVM__UV__Handle__UDP__alloc_cb]\nGetting UV::Handle::UDP#recv_buffer_length field failed.");
    goto END_OF_FUNC;
  }
  
  int32_t buffer_offset = env->get_field_int_by_name(env, stack, obj_uv_handle, "recv_buffer_offset", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in SPVM__UV__Handle__UDP__alloc_cb]\nGetting UV::Handle::UDP#recv_buffer_offset field failed.");
    goto END_OF_FUNC;
  }
  
  int32_t obj_buffer_length = env->length(env, stack, obj_buffer);
  if (buffer_offset < 0 || buffer_length < 0 || buffer_offset > obj_buffer_length || buffer_length > obj_buffer_length - buffer_offset) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in SPVM__UV__Handle__UDP__alloc_cb]\nInvalid recv_buffer range.");
    goto END_OF_FUNC;
  }
  
  const char* buffer = env->get_chars(env, stack, obj_buffer);
  
  uv_buf->base = (char*)buffer + buffer_offset;
  uv_buf->len = (size_t)buffer_length;
  
  END_OF_FUNC:
  
  env->leave_scope(env, stack, scope_id);
  
  env->free_stack(env, stack);
  
  return;
}

static void recv_cb(uv_udp_t* handle, ssize_t nread, const uv_buf_t* buf, const struct sockaddr* addr, unsigned flags) {
  SPVM__UV__Handle__HANDLE_DATA* uv_handle_data = (SPVM__UV__Handle__HANDLE_DATA*)handle->data;
  if (!uv_handle_data) {
    return;
  }
  
  SPVM_ENV* env = uv_handle_data->env;
  SPVM_VALUE* stack = env->new_stack(env);
  
  int32_t scope_id = env->enter_scope(env, stack);
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_udp = uv_handle_data->obj_uv_handle;
  SPVM_OBJ* obj_recv_cb = env->get_field_object_by_name(env, stack, obj_uv_udp, "recv_cb", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id || !obj_recv_cb) {
    goto END_OF_FUNC;
  }
  
  // Build SPVM string for received payload
  SPVM_OBJ* obj_data = NULL;
  if (nread > 0 && buf && buf->base) {
    obj_data = env->new_string(env, stack, buf->base, (int32_t)nread);
  }
  
  // Build sockaddr object if peer address is available
  SPVM_OBJ* obj_addr = NULL;
  if (addr) {
    struct sockaddr* addr_copy = env->new_memory_block(env, stack, sizeof(struct sockaddr_storage));
    memcpy(addr_copy, addr, addr->sa_family == AF_INET6 ? sizeof(struct sockaddr_in6) : sizeof(struct sockaddr_in));
    obj_addr = env->new_pointer_object_by_name(env, stack, "Sys::Socket::Sockaddr", addr_copy, &error_id, __func__, FILE_NAME, __LINE__);
    if (error_id) {
      env->set_exception(env, stack, env->get_exception(env, stack));
      goto END_OF_FUNC;
    }
  }
  
  stack[0].oval = obj_recv_cb;
  stack[1].oval = obj_uv_udp;
  stack[2].ival = (int32_t)nread;
  stack[3].oval = obj_data;
  stack[4].oval = obj_addr;
  stack[5].ival = (int32_t)flags;
  
  env->call_instance_method_by_name(env, stack, "", 5, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    env->set_exception(env, stack, env->get_exception(env, stack));
  }
  
  END_OF_FUNC:
  
  env->leave_scope(env, stack, scope_id);
  
  env->free_stack(env, stack);
  
  return;
}

static void send_cb(uv_udp_send_t* req, int status) {
  SPVM__UV__Handle__HANDLE_DATA* req_data = (SPVM__UV__Handle__HANDLE_DATA*)req->data;
  if (!req_data) {
    return;
  }
  
  SPVM_ENV* env = req_data->env;
  SPVM_VALUE* stack = env->new_stack(env);
  
  int32_t scope_id = env->enter_scope(env, stack);
  
  SPVM_OBJ* obj_req = req_data->obj_uv_handle;
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_send_cb = NULL;
  if (obj_req) {
    obj_send_cb = env->get_field_object_by_name(env, stack, obj_req, "send_cb", &error_id, __func__, FILE_NAME, __LINE__);
  }
  
  if (!error_id && obj_send_cb) {
    stack[0].oval = obj_send_cb;
    stack[1].oval = obj_req;
    stack[2].ival = status;
    env->call_instance_method_by_name(env, stack, "", 2, &error_id, __func__, FILE_NAME, __LINE__);
    if (error_id) {
      env->set_exception(env, stack, env->get_exception(env, stack));
    }
  }
  
  env->leave_scope(env, stack, scope_id);
  
  env->free_stack(env, stack);
  
  return;
}

int32_t SPVM__UV__Handle__UDP__new(SPVM_ENV* env, SPVM_VALUE* stack) {
  int32_t error_id = 0;
  
  uv_udp_t* uv_udp = env->new_memory_block(env, stack, sizeof(uv_udp_t));
  
  SPVM__UV__Handle__HANDLE_DATA* uv_handle_data = env->new_memory_block(env, stack, sizeof(SPVM__UV__Handle__HANDLE_DATA));
  uv_handle_data->env = env;
  uv_handle_data->stack = stack;
  
  uv_udp->data = uv_handle_data;
  
  SPVM_OBJ* obj_uv_udp = env->new_pointer_object_by_name(env, stack, "UV::Handle::UDP", uv_udp, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_handle_data->obj_uv_handle = obj_uv_udp;
  
  stack[0].oval = obj_uv_udp;
  
  return 0;
}

int32_t SPVM__UV__Handle__UDP__open(SPVM_ENV* env, SPVM_VALUE* stack) {
  SPVM_OBJ* obj_uv_udp = stack[0].oval;
  int32_t fd = stack[1].ival;
  
  if (!obj_uv_udp) {
    return env->die(env, stack, "$uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_udp_t* uv_udp = env->get_pointer(env, stack, obj_uv_udp);
  
#if defined(_WIN32)
  // Convert fd to socket handle on Windows
  int32_t status = uv_udp_open(uv_udp, (uv_os_sock_t)_get_osfhandle(fd));
#else
  int32_t status = uv_udp_open(uv_udp, fd);
#endif
  
  if (status != 0) {
    return env->die(env, stack, "uv_udp_open failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  return 0;
}

int32_t SPVM__UV__Handle__UDP__send(SPVM_ENV* env, SPVM_VALUE* stack) {
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_udp = stack[0].oval;
  SPVM_OBJ* obj_data = stack[1].oval;
  SPVM_OBJ* obj_addr = stack[2].oval;
  SPVM_OBJ* obj_send_cb = stack[3].oval;
  
  if (!obj_uv_udp) {
    return env->die(env, stack, "$uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  if (!obj_data) {
    return env->die(env, stack, "$data must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_udp_t* uv_udp = env->get_pointer(env, stack, obj_uv_udp);
  const char* data = env->get_chars(env, stack, obj_data);
  int32_t len = env->length(env, stack, obj_data);
  const struct sockaddr* addr = obj_addr ? env->get_pointer(env, stack, obj_addr) : NULL;
  
  uv_udp_send_t* req = env->new_memory_block(env, stack, sizeof(uv_udp_send_t));
  SPVM__UV__Handle__HANDLE_DATA* req_data = env->new_memory_block(env, stack, sizeof(SPVM__UV__Handle__HANDLE_DATA));
  req_data->env = env;
  req_data->stack = stack;
  
  // Match UV::Request::Send used by UV::Handle::UDP
  SPVM_OBJ* obj_req = env->new_pointer_object_by_name(env, stack, "UV::Request::Send", req, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  req_data->obj_uv_handle = obj_req;
  req->data = req_data;
  
  if (obj_send_cb) {
    env->set_field_object_by_name(env, stack, obj_req, "send_cb", obj_send_cb, &error_id, __func__, FILE_NAME, __LINE__);
    if (error_id) return error_id;
  }
  
  uv_buf_t buf = uv_buf_init((char*)data, (unsigned int)len);
  int32_t status = uv_udp_send(req, uv_udp, &buf, 1, addr, send_cb);
  if (status != 0) {
    return env->die(env, stack, "uv_udp_send failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  stack[0].oval = obj_req;
  
  return 0;
}

int32_t SPVM__UV__Handle__UDP__recv_start(SPVM_ENV* env, SPVM_VALUE* stack) {
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_udp = stack[0].oval;
  SPVM_OBJ* obj_recv_buffer = stack[1].oval;
  int32_t recv_buffer_length = stack[2].ival;
  SPVM_OBJ* obj_recv_cb = stack[3].oval;
  int32_t recv_buffer_offset = stack[4].ival;
  
  if (!obj_uv_udp) {
    return env->die(env, stack, "$uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  if (!obj_recv_buffer) {
    return env->die(env, stack, "$recv_buffer must be defined.", __func__, FILE_NAME, __LINE__);
  }
  if (!obj_recv_cb) {
    return env->die(env, stack, "$recv_cb must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  int32_t obj_buffer_length = env->length(env, stack, obj_recv_buffer);
  if (recv_buffer_offset < 0 || recv_buffer_length < 0 || recv_buffer_offset > obj_buffer_length || recv_buffer_length > obj_buffer_length - recv_buffer_offset) {
    return env->die(env, stack, "Invalid recv_buffer range.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_udp_t* uv_udp = env->get_pointer(env, stack, obj_uv_udp);
  
  env->set_field_object_by_name(env, stack, obj_uv_udp, "recv_buffer", obj_recv_buffer, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  env->set_field_int_by_name(env, stack, obj_uv_udp, "recv_buffer_length", recv_buffer_length, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  env->set_field_int_by_name(env, stack, obj_uv_udp, "recv_buffer_offset", recv_buffer_offset, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  env->set_field_object_by_name(env, stack, obj_uv_udp, "recv_cb", obj_recv_cb, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  int32_t status = uv_udp_recv_start(uv_udp, SPVM__UV__Handle__UDP__alloc_cb, recv_cb);
  if (status != 0) {
    return env->die(env, stack, "uv_udp_recv_start failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  return 0;
}

int32_t SPVM__UV__Handle__UDP__recv_stop(SPVM_ENV* env, SPVM_VALUE* stack) {
  SPVM_OBJ* obj_uv_udp = stack[0].oval;
  
  if (!obj_uv_udp) {
    return env->die(env, stack, "$uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_udp_t* uv_udp = env->get_pointer(env, stack, obj_uv_udp);
  
  int32_t status = uv_udp_recv_stop(uv_udp);
  if (status != 0) {
    return env->die(env, stack, "uv_udp_recv_stop failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  return 0;
}

int32_t SPVM__UV__Handle__UDP__connect(SPVM_ENV* env, SPVM_VALUE* stack) {
  SPVM_OBJ* obj_uv_udp = stack[0].oval;
  SPVM_OBJ* obj_addr = stack[1].oval;
  
  if (!obj_uv_udp) {
    return env->die(env, stack, "$uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  if (!obj_addr) {
    return env->die(env, stack, "$addr must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_udp_t* uv_udp = env->get_pointer(env, stack, obj_uv_udp);
  if (uv_is_closing((uv_handle_t*)uv_udp)) {
    return env->die(env, stack, "The handle is closing.", __func__, FILE_NAME, __LINE__);
  }
  
  const struct sockaddr* addr = env->get_pointer(env, stack, obj_addr);
  
  // Pass NULL to disconnect in libuv if needed in the future
  int32_t status = uv_udp_connect(uv_udp, addr);
  if (status != 0) {
    return env->die(env, stack, "uv_udp_connect failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  return 0;
}
