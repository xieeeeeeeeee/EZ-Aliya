package cn.qingliao.qingliao;

import java.io.*;
import java.net.URI;
import java.net.URISyntaxException;
import java.util.*;
import java.util.zip.*;
import javax.xml.parsers.SAXParserFactory;
import org.xml.sax.*;
import org.xml.sax.ext.DefaultHandler2;

/** Resolves the ordered visible slide list rather than guessing from package filenames. */
public final class PptxSlideOrder {
    private static final String REL_NS="http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private static final String STRICT_REL_NS="http://purl.oclc.org/ooxml/officeDocument/relationships";
    public static List<ZipEntry> entries(ZipFile zip) throws IOException {
        List<String> order=new ArrayList<>();
        parse(zip,"ppt/presentation.xml",new DefaultHandler2(){
            private boolean inList=false;
            @Override public void startElement(String uri,String local,String q,Attributes attrs)throws SAXException{
                if(local.equals("sldIdLst"))inList=true;
                if(inList && local.equals("sldId")) {
                    String id=attrs.getValue(REL_NS,"id");
                    if(id==null)id=attrs.getValue(STRICT_REL_NS,"id");
                    if(id==null || id.isEmpty())throw new SAXException("幻灯片引用缺失");
                    order.add(id);
                }
            }
            @Override public void endElement(String uri,String local,String q){if(local.equals("sldIdLst"))inList=false;}
        });
        Map<String,String> targets=new HashMap<>();
        Set<String> referenced=new HashSet<>(order);
        parse(zip,"ppt/_rels/presentation.xml.rels",new DefaultHandler2(){
            @Override public void startElement(String uri,String local,String q,Attributes attrs)throws SAXException{
                if(!local.equals("Relationship"))return;
                String id=attrs.getValue("Id");
                if(!referenced.contains(id))return;
                String type=attrs.getValue("Type");
                if(!(REL_NS+"/slide").equals(type) && !(STRICT_REL_NS+"/slide").equals(type))throw new SAXException("幻灯片引用类型错误");
                if("External".equalsIgnoreCase(attrs.getValue("TargetMode")))throw new SAXException("不支持外部幻灯片引用");
                try {
                    if(targets.put(id,normalize(attrs.getValue("Target")))!=null)throw new SAXException("幻灯片引用重复");
                } catch(IOException e){throw new SAXException(e);}
            }
        });
        List<ZipEntry> result=new ArrayList<>();
        for(String id:order) {
            String target=targets.get(id);
            ZipEntry entry=target==null?null:zip.getEntry(target);
            if(entry==null || entry.isDirectory())throw new IOException("幻灯片引用内容缺失");
            result.add(entry);
        }
        return result;
    }
    private static String normalize(String target)throws IOException {
        if(target==null || target.indexOf('\\')>=0)throw new IOException("幻灯片引用路径无效");
        try {
            URI uri=new URI(target);
            if(uri.isAbsolute() || uri.getAuthority()!=null || uri.getQuery()!=null || uri.getFragment()!=null)throw new IOException("不支持外部幻灯片引用");
            String path=uri.getPath();
            if(path==null || path.indexOf('\\')>=0 || path.indexOf('\0')>=0)throw new IOException("幻灯片引用路径无效");
            List<String> parts=new ArrayList<>();
            for(String part:path.split("/")) {
                if(part.equals(".."))throw new IOException("幻灯片引用不允许父目录路径");
                if(!part.isEmpty() && !part.equals("."))parts.add(part);
            }
            String result=(path.startsWith("/")?"":"ppt/")+String.join("/",parts);
            if(!result.startsWith("ppt/slides/") || !result.endsWith(".xml"))throw new IOException("幻灯片引用路径无效");
            return result;
        }catch(URISyntaxException e){throw new IOException("幻灯片引用路径无效",e);}
    }
    private static void parse(ZipFile zip,String name,DefaultHandler2 consumer)throws IOException {
        ZipEntry entry=zip.getEntry(name);
        if(entry==null)throw new IOException("PPTX 演示顺序信息缺失");
        try(InputStream source=zip.getInputStream(entry)) {
            InputStream bounded=new FilterInputStream(source){
                long read=0;
                void count(int n)throws IOException{if(n>0 && (read+=n)>64L*1024*1024)throw new IOException("PPTX 演示顺序信息过大");}
                @Override public int read()throws IOException{int n=super.read();if(n>=0)count(1);return n;}
                @Override public int read(byte[] b,int off,int len)throws IOException{int n=in.read(b,off,len);count(n);return n;}
            };
            SAXParserFactory factory=SAXParserFactory.newInstance();factory.setNamespaceAware(true);
            factory.setFeature("http://xml.org/sax/features/external-general-entities",false);
            factory.setFeature("http://xml.org/sax/features/external-parameter-entities",false);
            XMLReader reader=factory.newSAXParser().getXMLReader();
            reader.setContentHandler(consumer);reader.setErrorHandler(consumer);
            DefaultHandler2 security=new DefaultHandler2(){
                @Override public void startDTD(String name,String publicId,String systemId)throws SAXException{throw new SAXException("文档 XML 不允许 DTD");}
                @Override public InputSource resolveEntity(String publicId,String systemId){return new InputSource(new StringReader(""));}
            };
            reader.setEntityResolver(security);
            reader.setProperty("http://xml.org/sax/properties/lexical-handler",security);
            reader.parse(new InputSource(bounded));
        }catch(IOException e){throw e;}catch(Exception e){throw new IOException("PPTX 演示顺序信息不可读："+e.getMessage(),e);}
    }
}
