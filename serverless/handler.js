module.exports.hello = async (event) => {
  const name = event?.queryStringParameters?.name || "world";
  return {
    statusCode: 200,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ ok: true, message: `Hello, ${name}!` })
  };
};