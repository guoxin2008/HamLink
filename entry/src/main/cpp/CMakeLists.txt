cmake_minimum_required(VERSION 3.5.0)
project(hamlink_napi)

set(FT8_LIB_SRC
    ft8_lib/constants.c
    ft8_lib/crc.c
    ft8_lib/encode.c
    ft8_lib/ldpc.c
    ft8_lib/message.c
    ft8_lib/text.c
    ft8_lib/ft8/decode.c
    ft8_lib/common/monitor.c
    ft8_lib/fft/kiss_fft.c
    ft8_lib/fft/kiss_fftr.c
)

add_library(ft8 SHARED
    ft8_napi.cpp
    lotw_napi.cpp
    ${FT8_LIB_SRC}
)

target_include_directories(ft8 PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/ft8_lib
)

# libohcrypto：LoTW P12 解密（3DES/AES）与 TQ8 RSA 签名
# libz：TQ8 gzip 压缩
target_link_libraries(ft8 PUBLIC
    libace_napi.z.so
    libohcrypto.so
    libz.so
)
