// Copyright (c) 2026 Yuki Kimoto
// MIT License

#include "spvm_native.h"
#include "uv.h"
#include "spvm_uv.h"

static const char* FILE_NAME = "UV/Handle/TCP.c";

void SPVM__UV__Handle__TCP__connect_cb(uv_connect_t* uv_req, int status) {
  
  int32_t error_id = 0;
  
  SPVM__UV__Request__REQ_DATA* uv_req_data = (SPVM__UV__Request__REQ_DATA*)uv_req->data;
  
  SPVM_ENV* env = uv_req_data->env;
  SPVM_VALUE* stack = env->new_stack(env);
  
  int32_t scope_id = env->enter_scope(env, stack);
  
  SPVM_OBJ* obj_uv_req_connect = uv_req_data->obj_uv_req;
  SPVM_OBJ* obj_cb = env->get_field_object_by_name(env, stack, obj_uv_req_connect, "connect_cb", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[Unexpected Error]Getting 'connect_cb' field failed.");
    abort();
  }
  
  assert(obj_cb);
  stack[0].oval = obj_cb;
  stack[1].oval = obj_uv_req_connect;
  stack[2].ival = status;
  env->call_instance_method_by_name(env, stack, "", 3, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Handle__TCP__connect_cb]\n%s", env->get_exception_chars(env, stack));
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_req_connect, "connect_cb", NULL, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Handle__TCP__connect_cb]\n%s", env->get_exception_chars(env, stack));
  }
  
  SPVM_OBJ* obj_uv_loop = env->get_field_object_by_name(env, stack, obj_uv_req_connect, "loop", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Handle__TCP__connect_cb]\n%s", env->get_exception_chars(env, stack));
  }
  else if (obj_uv_loop) {
    stack[0].oval = obj_uv_loop;
    stack[1].oval = obj_uv_req_connect;
    env->call_instance_method_by_name(env, stack, "delete_uv_request", 2, &error_id, __func__, FILE_NAME, __LINE__);
    if (error_id) {
      spvm_diag("[An exception is converted to a warning in SPVM__UV__Handle__TCP__connect_cb]\n%s", env->get_exception_chars(env, stack));
    }
  }
  
  env->leave_scope(env, stack, scope_id);
  
  env->free_stack(env, stack);
  
}

int32_t SPVM__UV__Handle__TCP__new(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  uv_tcp_t* uv_tcp = env->new_memory_block(env, stack, sizeof(uv_tcp_t));
  
  SPVM__UV__Handle__HANDLE_DATA* uv_handle_data = env->new_memory_block(env, stack, sizeof(SPVM__UV__Handle__HANDLE_DATA));
  uv_handle_data->env = env;
  uv_handle_data->stack = stack;
  
  uv_tcp->data = uv_handle_data;
  
  SPVM_OBJ* obj_uv_tcp = env->new_pointer_object_by_name(env, stack, "UV::Handle::TCP", uv_tcp, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_handle_data->obj_uv_handle = obj_uv_tcp;
  
  stack[0].oval = obj_uv_tcp;
  
  return 0;
}

int32_t SPVM__UV__Handle__TCP__open(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_tcp = stack[0].oval;
  int32_t fd = stack[1].ival;
  
  if (!obj_uv_tcp) {
    return env->die(env, stack, "$uv_tcp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_tcp_t* uv_tcp = env->get_pointer(env, stack, obj_uv_tcp);
  
  #if defined(_WIN32)
    // Convert fd to socket handle on Windows
    int32_t status = uv_tcp_open(uv_tcp, (uv_os_sock_t)_get_osfhandle(fd));
  #else
    int32_t status = uv_tcp_open(uv_tcp, fd);
  #endif
  
  if (!(status == 0)) {
    return env->die(env, stack, "uv_tcp_open failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  return 0;
}

int32_t SPVM__UV__Handle__TCP__connect(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_tcp = stack[0].oval;
  SPVM_OBJ* obj_uv_req_connect = stack[1].oval;
  SPVM_OBJ* obj_addr = stack[2].oval;
  SPVM_OBJ* obj_cb = stack[3].oval;
  
  if (!obj_uv_tcp) {
    return env->die(env, stack, "$uv_tcp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!obj_uv_req_connect) {
    return env->die(env, stack, "$uv_req_connect must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!obj_addr) {
    return env->die(env, stack, "$addr must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!obj_cb) {
    return env->die(env, stack, "$cb must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_tcp_t* uv_tcp = env->get_pointer(env, stack, obj_uv_tcp);
  if (uv_is_closing((uv_handle_t*)uv_tcp)) {
    return env->die(env, stack, "The handle is closing.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_connect_t* uv_req_connect = env->get_pointer(env, stack, obj_uv_req_connect);
  const struct sockaddr* addr = env->get_pointer(env, stack, obj_addr);
  
  env->set_field_object_by_name(env, stack, obj_uv_req_connect, "connect_cb", obj_cb, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  int32_t status = uv_tcp_connect(uv_req_connect, uv_tcp, addr, SPVM__UV__Handle__TCP__connect_cb);
  if (!(status == 0)) {
    return env->die(env, stack, "uv_tcp_connect failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  SPVM_OBJ* obj_uv_loop = env->get_field_object_by_name(env, stack, obj_uv_tcp, "loop", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  if (!obj_uv_loop) {
    return env->die(env, stack, "The loop of $uv_tcp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_req_connect, "loop", obj_uv_loop, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  stack[0].oval = obj_uv_loop;
  stack[1].oval = obj_uv_req_connect;
  env->call_instance_method_by_name(env, stack, "set_uv_request", 2, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  return 0;
}
