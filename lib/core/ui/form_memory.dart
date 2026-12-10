/// Hesap ekranlarındaki girdileri uygulama açık kaldığı sürece bellekte tutar;
/// bir hesaba geri döndüğünüzde değerler aynen yerinde olur.
class FormMemory {
  FormMemory._();
  static final Map<String, String> _values = {};

  static String? get(String key) => _values[key];
  static void set(String key, String value) => _values[key] = value;
}
