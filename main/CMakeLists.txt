idf_component_register(SRCS "main.c" "net.c" "irc.c" "battery.c")

# Zig turns app.zig into C, and ESP-IDF's own compiler builds that C. The
# target says ARM only because its memory layout matches the ESP32-S3's; the
# generated code checks this while compiling.
execute_process(COMMAND zig env OUTPUT_VARIABLE zig_env COMMAND_ERROR_IS_FATAL ANY)
string(REGEX MATCH "lib_dir[^\"]*\"([^\"]+)\"" _ "${zig_env}")
set(zig_lib "${CMAKE_MATCH_1}")

file(GLOB zig_sources CONFIGURE_DEPENDS
     "${CMAKE_CURRENT_SOURCE_DIR}/*.zig" "${CMAKE_CURRENT_SOURCE_DIR}/*.bdf")
set(zig_c "${CMAKE_CURRENT_BINARY_DIR}/app.c")
add_custom_command(
    OUTPUT "${zig_c}"
    COMMAND zig build-obj "${CMAKE_CURRENT_SOURCE_DIR}/app.zig"
            -target arm-freestanding-eabi -ofmt=c -OReleaseSafe
            "-femit-bin=${zig_c}"
    DEPENDS ${zig_sources}
    VERBATIM)

target_sources(${COMPONENT_LIB} PRIVATE "${zig_c}")
target_include_directories(${COMPONENT_LIB} PRIVATE "${zig_lib}")
set_source_files_properties("${zig_c}" PROPERTIES COMPILE_OPTIONS "-w")
