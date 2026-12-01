package dev.bilimusic.desktop

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Base64
import org.json.JSONObject

internal class DesktopLoginStore(private val file: File) {
 private val windows = System.getProperty("os.name").startsWith("Windows")
 private val profile = java.security.MessageDigest.getInstance("SHA-256")
  .digest(file.parentFile.canonicalPath.toByteArray(Charsets.UTF_8))
  .joinToString("") { "%02x".format(it) }

 fun save(account: BiliAccount) {
  val json = JSONObject().put("cookie", account.cookie).put("csrf", account.csrf)
  if (!windows) {
   val encoded = Base64.getEncoder().encodeToString(json.toString().toByteArray(Charsets.UTF_8))
   val result = secretCommand("store", encoded)
    ?: error("请安装 libsecret-tools 并启用桌面密钥环，以保存登录状态")
   check(result.first == 0) { "无法保存到桌面密钥环，请确认密钥环已解锁" }
   return
  }
  val encrypted = crypt(Base64.getEncoder().encodeToString(json.toString().toByteArray(Charsets.UTF_8)), "Protect")
  file.parentFile.mkdirs()
  val temporary = Files.createTempFile(file.parentFile.toPath(), "login-", ".tmp")
  try {
   Files.writeString(temporary, encrypted)
   Files.move(temporary, file.toPath(), StandardCopyOption.REPLACE_EXISTING)
  } finally {
   Files.deleteIfExists(temporary)
  }
 }

 fun restore(client: BiliAccountClient): BiliAccount? {
  val credentials = storedCredentials() ?: return null
  return client.restoreAccount(credentials.first, credentials.second)
 }

 private fun storedCredentials(): Pair<String, String>? {
  val encoded = if (windows) {
   if (!file.isFile) return null
   crypt(file.readText(), "Unprotect")
  } else {
   val result = secretCommand("lookup") ?: return null
   if (result.first != 0 || result.second.isBlank()) return null
   result.second
  }
  val decoded = Base64.getDecoder().decode(encoded)
  val json = JSONObject(decoded.toString(Charsets.UTF_8))
  return json.getString("cookie") to json.getString("csrf")
 }

 fun clear() {
  if (windows) {
   Files.deleteIfExists(file.toPath())
  } else {
   val result = secretCommand("clear") ?: return
   check(result.first in 0..1) { "无法清除桌面密钥环中的登录凭据" }
  }
 }

 private fun secretTool(): String? {
  System.getenv("BILIMUSIC_SECRET_TOOL")?.let { if (File(it).isFile) return it }
  return System.getenv("PATH").orEmpty().split(File.pathSeparatorChar)
   .map { File(it, "secret-tool") }.firstOrNull(File::isFile)?.absolutePath
 }

 private fun secretCommand(action: String, input: String? = null): Pair<Int, String>? {
  val tool = secretTool() ?: return null
  val command = mutableListOf(tool, action)
  if (action == "store") command += "--label=BiliMusic"
  command += listOf("service", "dev.bilimusic", "profile", profile)
  val process = ProcessBuilder(command).redirectError(ProcessBuilder.Redirect.DISCARD).start()
  process.outputStream.bufferedWriter(Charsets.UTF_8).use { writer ->
   if (input != null) { writer.write(input); writer.newLine() }
  }
  if (!process.waitFor(20, java.util.concurrent.TimeUnit.SECONDS)) {
   process.destroyForcibly()
   error("桌面密钥环没有响应，请确认密钥环已解锁")
  }
  val output = process.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText().trim() }
  return process.exitValue() to output
 }

 private fun crypt(input: String, operation: String): String {
  val command = "Add-Type -AssemblyName System.Security; " +
   "[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::$operation(" +
   "[Convert]::FromBase64String([Console]::In.ReadToEnd()), " +
   "\$null, [Security.Cryptography.DataProtectionScope]::CurrentUser))"
  val process = ProcessBuilder("powershell.exe", "-NoProfile", "-NonInteractive", "-Command", command)
   .redirectError(ProcessBuilder.Redirect.DISCARD).start()
  process.outputStream.bufferedWriter(Charsets.US_ASCII).use { it.write(input) }
  val result = process.inputStream.bufferedReader(Charsets.US_ASCII).use { it.readText().trim() }
  check(process.waitFor() == 0 && result.isNotEmpty()) { "无法访问 Windows 登录凭据存储" }
  return result
 }
}
