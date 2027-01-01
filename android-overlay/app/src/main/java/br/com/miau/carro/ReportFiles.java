package br.com.miau.carro;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.pdf.PdfDocument;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.List;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;

/** Local PDF export: no network, no attachments, bounded pages and output. */
final class ReportFiles {
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private static final int W=595,H=842,M=42,CONTENT=W-2*M;
    ReportFiles(MainActivity activity, BinaryMessenger messenger) {
        new MethodChannel(messenger,"br.com.miau.carro/reports").setMethodCallHandler((call,result)->{
            if (!"pdf".equals(call.method)) { result.notImplemented(); return; }
            final String title=call.argument("title"), subtitle=call.argument("subtitle");
            final List<String> rows=call.argument("rows");
            IO.execute(()->{
                try {
                    if (title==null || subtitle==null || rows==null || title.length()>500 ||
                        subtitle.length()>1000 || rows.size()>2000) throw new IOException("Report limit");
                    byte[] bytes=build(title,subtitle,rows);
                    activity.runOnUiThread(()->result.success(bytes));
                } catch(Exception e) {
                    activity.runOnUiThread(()->result.error("report","Relatório excede o limite ou não pôde ser gerado.",null));
                }
            });
        });
    }
    private static TextPaint paint(int size, boolean bold) {
        TextPaint p=new TextPaint(Paint.ANTI_ALIAS_FLAG); p.setTextSize(size);
        p.setColor(Color.rgb(38,31,39)); p.setTypeface(Typeface.create("sans-serif",bold?Typeface.BOLD:Typeface.NORMAL)); return p;
    }
    private static StaticLayout layout(String text, TextPaint paint) {
        return StaticLayout.Builder.obtain(text,0,text.length(),paint,CONTENT)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(false).build();
    }
    private static void draw(Canvas canvas, StaticLayout block,int y) {
        canvas.save(); canvas.translate(M,y); block.draw(canvas); canvas.restore();
    }
    private static byte[] build(String title,String subtitle,List<String> rows) throws Exception {
        PdfDocument pdf=new PdfDocument();
        try(ByteArrayOutputStream out=new ByteArrayOutputStream()) {
            TextPaint body=paint(11,false), heading=paint(17,true), footer=paint(10,false);
            StaticLayout head=layout(title,heading), sub=layout(subtitle,body);
            int top=M+head.getHeight()+sub.getHeight()+20;
            if(top>H/2)throw new IOException("Header");
            int pageNumber=0,index=0;
            do {
                if(++pageNumber>250)throw new IOException("Pages");
                PdfDocument.Page page=pdf.startPage(new PdfDocument.PageInfo.Builder(W,H,pageNumber).create());
                try {
                    Canvas canvas=page.getCanvas();
                    draw(canvas,head,M); draw(canvas,sub,M+head.getHeight()+6);
                    int y=top;
                    while(index<rows.size()) {
                        String row=rows.get(index);
                        if(row==null || row.length()>1000)throw new IOException("Row");
                        StaticLayout block=layout(row,body);
                        if(block.getHeight()>H-top-M-24)throw new IOException("Row length");
                        if(y+block.getHeight()>H-M-24)break;
                        draw(canvas,block,y); y+=block.getHeight()+12; index++;
                    }
                    if(rows.isEmpty())draw(canvas,layout("Nenhum registro neste período.",body),y);
                    draw(canvas,layout("Miau Carro  •  Página "+pageNumber,footer),H-M);
                } finally { pdf.finishPage(page); }
            }while(index<rows.size());
            pdf.writeTo(out);
            if(out.size()>16*1024*1024)throw new IOException("Size");
            return out.toByteArray();
        } finally { pdf.close(); }
    }
}
