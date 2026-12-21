// Copyright (c) 2026 Yuki Kimoto
// MIT License

#include "spvm_native.h"
#include "uv.h"
#include "spvm_uv.h"

static const char* FILE_NAME = "UV/Request/Connect.c";

int32_t SPVM__UV__Request__Connect__new(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  uv_connect_t* uv_req_connect = env->new_memory_block(env, stack, sizeof(uv_connect_t));
  
  SPVM__UV__Request__REQ_DATA* uv_req_data = env->new_memory_block(env, stack, sizeof(SPVM__UV__Request__REQ_DATA));
  uv_req_data->env = env;
  uv_req_data->stack = stack;
  uv_req_connect->data = uv_req_data;
  
  SPVM_OBJ* obj_uv_req_connect = env->new_pointer_object_by_name(env, stack, "UV::Request::Connect", uv_req_connect, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_req_data->obj_uv_req = obj_uv_req_connect;
  
  stack[0].oval = obj_uv_req_connect;
  
  return 0;
}
