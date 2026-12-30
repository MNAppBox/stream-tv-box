package com.example.stream_box_tv;

import java.io.IOException;
import okhttp3.Dispatcher;
import okhttp3.Interceptor;
import okhttp3.OkHttpClient;
import okhttp3.Response;

/** A disposable call scope over exactly one retained, route-specific client. */
final class RouteHttpSession {
    private final RouteClientSlots.RequestScope scope = new RouteClientSlots.RequestScope();
    final OkHttpClient client;

    private RouteHttpSession(OkHttpClient base) {
        client = base.newBuilder()
                .dispatcher(new Dispatcher())
                .addInterceptor(this::guarded)
                .addNetworkInterceptor(this::guarded)
                .build();
    }

    static RouteHttpSession open(OkHttpClient base) { return new RouteHttpSession(base); }

    void seal() { scope.close(); }

    private Response guarded(Interceptor.Chain chain) throws IOException {
        scope.requireOpen();
        Response response = chain.proceed(chain.request());
        try {
            scope.requireOpen();
            return response;
        } catch (IOException closed) {
            response.close();
            throw closed;
        }
    }
}
