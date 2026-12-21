// Copyright (c) 2026 Yuki Kimoto
// MIT License

#include "spvm_native.h"
#include "uv.h"
#include "spvm_uv.h"

static const char* FILE_NAME = "UV/Request/Send.c";

void SPVM__UV__Request__Send__send_cb(uv_udp_send_t* uv_req, int status) {
  
  int32_t error_id = 0;
  
  SPVM__UV__Request__REQ_DATA* uv_req_data = (SPVM__UV__Request__REQ_DATA*)uv_req->data;
  
  SPVM_ENV* env = uv_req_data->env;
  SPVM_VALUE* stack = env->new_stack(env);
  
  int32_t scope_id = env->enter_scope(env, stack);
  
  SPVM_OBJ* obj_uv_req_send = uv_req_data->obj_uv_req;
  SPVM_OBJ* obj_cb = env->get_field_object_by_name(env, stack, obj_uv_req_send, "send_cb", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[Unexpected Error]Getting 'send_cb' field failed.");
    abort();
  }
  
  assert(obj_cb);
  stack[0].oval = obj_cb;
  stack[1].oval = obj_uv_req_send;
  stack[2].ival = status;
  env->call_instance_method_by_name(env, stack, "", 3, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Request__Send__send_cb]\n%s", env->get_exception_chars(env, stack));
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_req_send, "send_cb", NULL, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Request__Send__send_cb]\n%s", env->get_exception_chars(env, stack));
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_req_send, "send_buffer", NULL, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Request__Send__send_cb]\n%s", env->get_exception_chars(env, stack));
  }
  
  SPVM_OBJ* obj_uv_loop = env->get_field_object_by_name(env, stack, obj_uv_req_send, "loop", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in SPVM__UV__Request__Send__send_cb]\n%s", env->get_exception_chars(env, stack));
  }
  else if (obj_uv_loop) {
    stack[0].oval = obj_uv_loop;
    stack[1].oval = obj_uv_req_send;
    env->call_instance_method_by_name(env, stack, "delete_uv_request", 2, &error_id, __func__, FILE_NAME, __LINE__);
    if (error_id) {
      spvm_diag("[An exception is converted to a warning in SPVM__UV__Request__Send__send_cb]\n%s", env->get_exception_chars(env, stack));
    }
  }
  
  env->leave_scope(env, stack, scope_id);
  
  env->free_stack(env, stack);
  
}

int32_t SPVM__UV__Request__Send__new(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  uv_udp_send_t* uv_req_send = env->new_memory_block(env, stack, sizeof(uv_udp_send_t));
  
  SPVM__UV__Request__REQ_DATA* uv_req_data = env->new_memory_block(env, stack, sizeof(SPVM__UV__Request__REQ_DATA));
  uv_req_data->env = env;
  uv_req_data->stack = stack;
  uv_req_send->data = uv_req_data;
  
  SPVM_OBJ* obj_uv_req_send = env->new_pointer_object_by_name(env, stack, "UV::Request::Send", uv_req_send, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_req_data->obj_uv_req = obj_uv_req_send;
  
  stack[0].oval = obj_uv_req_send;
  
  return 0;
}

int32_t SPVM__UV__Request__Send__send(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_req_send = stack[0].oval;
  SPVM_OBJ* obj_uv_udp = stack[1].oval;
  SPVM_OBJ* obj_buffer = stack[2].oval;
  int32_t buffer_length = stack[3].ival;
  SPVM_OBJ* obj_addr = stack[4].oval;
  SPVM_OBJ* obj_cb = stack[5].oval;
  int32_t buffer_offset = stack[6].ival;
  
  if (!obj_uv_req_send) {
    return env->die(env, stack, "$uv_req_send must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!obj_uv_udp) {
    return env->die(env, stack, "$uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!obj_buffer) {
    return env->die(env, stack, "$buffer must be defined.", __func__, FILE_NAME, __LINE__);
  }
  int32_t max_buffer_length = env->length(env, stack, obj_buffer);
  
  if (!(buffer_length >= 0)) {
    return env->die(env, stack, "$buffer_length must be a non-negative number.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!(buffer_offset + buffer_length <= max_buffer_length)) {
    return env->die(env, stack, "$buffer_offset + $buffer_length must be less than or equal to the length of $buffer.", __func__, FILE_NAME, __LINE__);
  }
  
  if (!obj_cb) {
    return env->die(env, stack, "$cb must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_req_send, "send_cb", obj_cb, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  env->set_field_object_by_name(env, stack, obj_uv_req_send, "send_buffer", obj_buffer, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_udp_t* uv_udp = env->get_pointer(env, stack, obj_uv_udp);
  
  const char* buffer = env->get_chars(env, stack, obj_buffer);
  
  const struct sockaddr* addr = obj_addr ? env->get_pointer(env, stack, obj_addr) : NULL;
  
  uv_udp_send_t* uv_req_send = env->get_pointer(env, stack, obj_uv_req_send);
  
  uv_buf_t uv_buf = {0};
  uv_buf.base = (char*)buffer + buffer_offset;
  uv_buf.len = buffer_length;
  
  int32_t status = uv_udp_send(uv_req_send, uv_udp, &uv_buf, 1, addr, SPVM__UV__Request__Send__send_cb);
  
  if (!(status == 0)) {
    return env->die(env, stack, "uv_udp_send failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  SPVM_OBJ* obj_uv_loop = env->get_field_object_by_name(env, stack, obj_uv_udp, "loop", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  if (!obj_uv_loop) {
    return env->die(env, stack, "The loop of $uv_udp must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_req_send, "loop", obj_uv_loop, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  stack[0].oval = obj_uv_loop;
  stack[1].oval = obj_uv_req_send;
  env->call_instance_method_by_name(env, stack, "set_uv_request", 2, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  return 0;
}
