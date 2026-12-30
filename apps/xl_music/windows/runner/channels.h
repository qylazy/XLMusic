#ifndef XLMUSIC_CHANNELS_H_
#define XLMUSIC_CHANNELS_H_

#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace xl {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;
using Bytes = std::vector<uint8_t>;
using Channel = flutter::MethodChannel<Value>;
using Call = flutter::MethodCall<Value>;
using Result = flutter::MethodResult<Value>;
using Reply = std::unique_ptr<Result>;

inline const Value* Find(const Value* object, const char* key) {
  if (auto map = std::get_if<Map>(object)) {
    auto found = map->find(Value(key));
    if (found != map->end()) return &found->second;
  }
  return nullptr;
}
inline std::string String(const Value* value) {
  auto text = std::get_if<std::string>(value);
  return text ? *text : std::string();
}
inline std::string Text(const Value* object, const char* key) {
  return String(Find(object, key));
}
inline int64_t Number(const Value* object, const char* key, int64_t otherwise = 0) {
  auto value = Find(object, key);
  if (auto n = std::get_if<int32_t>(value)) return *n;
  if (auto n = std::get_if<int64_t>(value)) return *n;
  return otherwise;
}
inline bool Flag(const Value* value) {
  auto flag = std::get_if<bool>(value);
  return flag && *flag;
}
inline std::wstring Wide(const std::string& text) {
  if (text.empty() || text.size() > INT_MAX || text.find('\0') != std::string::npos)
    return {};
  const int size = static_cast<int>(text.size());
  const int count =
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), size, nullptr, 0);
  if (count <= 0) return {};
  std::wstring out(static_cast<size_t>(count), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), size, out.data(), count);
  return out;
}
inline const flutter::StandardMethodCodec* Codec() {
  return &flutter::StandardMethodCodec::GetInstance();
}
inline void Send(Channel& channel, const std::string& name, Value value) {
  channel.InvokeMethod(name, std::make_unique<Value>(std::move(value)));
}
}  // namespace xl
#endif
