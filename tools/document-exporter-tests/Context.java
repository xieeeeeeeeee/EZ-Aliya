package android.content;
import java.io.File;
/** Test filesystem boundary only. Never packaged with the application. */
public class Context {
    private final File cache;
    public Context(File cache) { this.cache = cache; }
    public File getCacheDir() { return cache; }
}
