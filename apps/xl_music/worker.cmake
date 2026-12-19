# Build against the native desktop host and install next to the Flutter runner.
find_program(XL_CARGO cargo REQUIRED)
set(XL_ROOT "${CMAKE_CURRENT_LIST_DIR}/../..")
set(XL_WORKER_DIR "${CMAKE_CURRENT_BINARY_DIR}/source-worker")
add_custom_target(xl_source_worker ALL
  COMMAND "${XL_CARGO}" build --locked --release --package xl-source-worker
          --target-dir "${XL_WORKER_DIR}"
  WORKING_DIRECTORY "${XL_ROOT}"
  VERBATIM)
add_dependencies(${BINARY_NAME} xl_source_worker)
install(PROGRAMS "${XL_WORKER_DIR}/release/xl-source-worker${CMAKE_EXECUTABLE_SUFFIX}"
  DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
