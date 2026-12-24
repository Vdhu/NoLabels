#!/data/data/com.termux/files/usr/bin/bash
# Сборка LSPosed-модуля NoLabels прямо в Termux
set -e
pkg install -y openjdk-17 aapt aapt2 d8 apksigner zip

W="$HOME/nolabels"
rm -rf "$W"
mkdir -p "$W"/{stub/de/robv/android/xposed/callbacks,src/nolabels,assets,out/stub,out/cls}
cd "$W"

# Ресурсы Android берём прямо из системы телефона
RES=/system/framework/framework-res.apk
[ -r "$RES" ] || { echo "Нет доступа к $RES"; exit 1; }

# Минимальные заглушки Android вместо android.jar
mkdir -p stub/android/view stub/android/widget
cat > stub/android/view/ViewParent.java <<'J'
package android.view;
public interface ViewParent {}
J
cat > stub/android/widget/TextView.java <<'J'
package android.widget;
public class TextView {
  public final android.view.ViewParent getParent() { return null; }
}
J

# Заглушки Xposed API: нужны только для компиляции, в APK не попадают
S=stub/de/robv/android/xposed
cat > $S/IXposedHookLoadPackage.java <<'J'
package de.robv.android.xposed;
public interface IXposedHookLoadPackage {
  void handleLoadPackage(de.robv.android.xposed.callbacks.XC_LoadPackage.LoadPackageParam p) throws Throwable;
}
J
cat > $S/XC_MethodHook.java <<'J'
package de.robv.android.xposed;
public abstract class XC_MethodHook {
  public static class MethodHookParam { public Object thisObject; public Object[] args; }
  public class Unhook {}
  protected void beforeHookedMethod(MethodHookParam p) throws Throwable {}
}
J
cat > $S/XposedBridge.java <<'J'
package de.robv.android.xposed;
public final class XposedBridge {
  public static java.util.Set<XC_MethodHook.Unhook> hookAllMethods(Class<?> c, String n, XC_MethodHook h) { return null; }
  public static void log(String s) {}
}
J
cat > $S/callbacks/XC_LoadPackage.java <<'J'
package de.robv.android.xposed.callbacks;
public abstract class XC_LoadPackage {
  public static final class LoadPackageParam { public String packageName; public ClassLoader classLoader; }
}
J

# Сам модуль
cat > src/nolabels/Hook.java <<'J'
package nolabels;

import android.widget.TextView;
import de.robv.android.xposed.*;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

public class Hook implements IXposedHookLoadPackage {
  public void handleLoadPackage(XC_LoadPackage.LoadPackageParam p) {
    if (!"com.android.launcher3".equals(p.packageName)) return;
    XposedBridge.log("NoLabels: loaded");
    XposedBridge.hookAllMethods(TextView.class, "setText", new XC_MethodHook() {
      @Override
      protected void beforeHookedMethod(MethodHookParam m) {
        if (m.args.length == 0 || !(m.args[0] instanceof CharSequence)) return;
        if (isIcon(m.thisObject)) m.args[0] = "";
      }
    });
  }

  // Значки лаунчера (BubbleTextView), кроме меню по долгому нажатию
  private static boolean isIcon(Object v) {
    Object parent = ((TextView) v).getParent();
    if (parent != null && parent.getClass().getName().contains("DeepShortcut")) return false;
    for (Class<?> c = v.getClass(); c != null; c = c.getSuperclass()) {
      String n = c.getName();
      if (n.contains("DeepShortcut")) return false;
      if (n.equals("com.android.launcher3.BubbleTextView")) return true;
    }
    return false;
  }
}
J
echo "nolabels.Hook" > assets/xposed_init

cat > AndroidManifest.xml <<'X'
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.nolabels" android:versionCode="1" android:versionName="1.0">
  <application android:label="NoLabels">
    <meta-data android:name="xposedmodule" android:value="true"/>
    <meta-data android:name="xposeddescription" android:value="Hide icon labels"/>
    <meta-data android:name="xposedminversion" android:value="93"/>
  </application>
</manifest>
X

javac --release 8 -d out/stub $(find stub -name '*.java')
javac --release 8 -cp out/stub -d out/cls src/nolabels/Hook.java
d8 --min-api 31 --classpath out/stub --output out $(find out/cls -name '*.class')
aapt2 link -I "$RES" --manifest AndroidManifest.xml -A assets \
  --min-sdk-version 31 --target-sdk-version 35 -o out/app.apk
(cd out && zip -q app.apk classes.dex)

[ -f "$HOME/nolabels.jks" ] || keytool -genkeypair -keystore "$HOME/nolabels.jks" \
  -storepass android -keypass android -alias k -keyalg RSA -validity 10000 -dname CN=nolabels
apksigner sign --ks "$HOME/nolabels.jks" --ks-pass pass:android --out NoLabels.apk out/app.apk

cp NoLabels.apk /sdcard/Download/ && echo "ГОТОВО: Download/NoLabels.apk"
