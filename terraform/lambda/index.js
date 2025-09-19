exports.handler = async (event) => {
  const name = event?.queryStringParameters?.name || "world";
  return {
    statusCode: 200,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      ok: true,
      message: `Hello, ${name}!`,
      received: {
        method: event?.requestContext?.http?.method,
        path: event?.rawPath,
        query: event?.queryStringParameters || null
      }
    })
  };
};
